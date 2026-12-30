/// Web socket hub of the embedded host.
///
/// Owns the open connections, translates inbound [ClientMessage]s into
/// [QuizEngineEvent]s and pushes every engine transition back to the clients as
/// a redacted [GameSnapshotMessage].
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:shelf/shelf.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../core/diagnostics/diagnostics_collector.dart';
import '../../core/engine/guest_wifi_cubit.dart';
import '../../core/engine/meme_action_events.dart';
import '../../core/engine/player_avatars.dart';
import '../../core/engine/quiz_engine_bloc.dart';
import '../../core/engine/session_access.dart';
import '../../core/data/game_protocol_builder.dart';
import '../../core/data/session_recovery.dart';
import '../../core/models/models.dart';
import '../../core/models/room_limits.dart';
import '../../core/protocol/messages.dart';
import '../../core/sync/clock.dart';
import '../../core/sync/clock_sync.dart';
import '../meme_blocks.dart';
import '../server_contract.dart';
import 'diagnostics_pull.dart';
import 'socket_upgrade.dart';

/// One open web socket, possibly not joined yet.
final class _Connection {
  _Connection({
    required this.id,
    required this.sendFrame,
    required this.closeSocket,
    this.sendSpliced,
  });

  final String id;
  final void Function(String) sendFrame;

  /// Sends a frame that is `head + shared + tail`, where `shared` is the
  /// same string for many connections (a relay fans it out, #152); `null`
  /// sends the joined frame.
  final void Function(SplicedFrame frame)? sendSpliced;
  final Future<void> Function() closeSocket;
  StreamSubscription<dynamic>? subscription;
  int windowStart = 0;
  int frames = 0;
  Timer? handshakeTimeout;
  Timer? identityRetry;
  int lastFrameAt = 0;
  int _draftWindowStart = 0;
  int _drafts = 0;

  /// At most ten drafts per second; a player sends about three.
  bool allowsDraft(int now) {
    if (now - _draftWindowStart >= 1000000) {
      _draftWindowStart = now;
      _drafts = 0;
    }
    return ++_drafts <= 10;
  }

  /// Authoritative player id; `null` until the join request was accepted.
  String? playerId;

  /// The team whose chat this player was sent last (#189).
  String? chatTeam;

  /// A remote control of the host (#98), accepted with the host's token.
  bool isCoHost = false;

  /// Pictures of creative tasks arriving in pieces (#101).
  final Map<String, List<String?>> uploads = {};

  /// The party as this device sees it, and the media it can open (#228).
  MemeState? memeView;
  final Set<String> sentGrants = {};

  /// Whether this socket only watches (TV screen); it never owns a player.
  bool isSpectator = false;

  /// Whether the client applies roster deltas, and the roster revision it
  /// holds (`null`: none yet, the next snapshot carries the whole roster).
  bool snapshotDeltas = false;
  int? rosterRevision;
  int? gameRevision;

  /// Whether the client applies changes inside of a field, too (#216).
  bool partDeltas = false;

  /// The game this socket holds while it gets one of its own (its memes, the
  /// stake of its team); `null` while it holds the same as everybody.
  _OwnGame? ownGame;
  bool isLobby = false;
  JoinRequest? pendingJoin;

  /// How often this socket changed its picture (#167).
  int avatarChanges = 0;

  /// Whether a join request of this socket waits in the join line (#152).
  bool queuedJoin = false;
  int failedCodes = 0;
  String? spectatorCodeHash;

  void send(ServerMessage message) {
    try {
      if (sendSpliced != null && message is GameSnapshotMessage) {
        if (message.encodeSpliced() case final frame?) {
          sendSpliced!(frame);
          return;
        }
      }
      sendFrame(message.encode());
    } on Object {
      // Losing a frame on a dying socket is not worth tearing the hub down.
    }
  }
}

/// What every connection of one broadcast shares: the guest game encoded
/// once (lazily, on the first connection that sees it unchanged) and the
/// media keys (#121).
final class _SharedSnapshot {
  _SharedSnapshot(this._game, this.mediaKeys);

  final GameState _game;
  final List<MediaPreloadKey> mediaKeys;
  late final String encodedGame = jsonEncode(_game.toJson());

  /// The top-level fields of the game without its players, each encoded
  /// once, for clients that take deltas (#152).
  late final Map<String, String> fields = _encodedFields(
    _game.copyWith(players: const {}),
  );

  /// The game fields sent for each base revision in this broadcast: most
  /// connections share one, so its frame is built (and relayed) once.
  final Map<int?, ({String encoded, GameDelta delta})> deltas = {};
}

/// A game only one connection gets, field by field as it was sent: the next
/// snapshot carries what differs from it. Built from nothing but the view of
/// that player, so a delta can never tell more than the whole view would.
final class _OwnGame {
  _OwnGame({required this.revision, required this.fields, required this.meme});

  /// Counts the snapshots of this connection only.
  final int revision;
  final Map<String, String> fields;

  /// The fields inside of `meme`; `null` without a party or when the client
  /// takes the field as a whole.
  final Map<String, String>? meme;

  /// What a client that holds [before] lacks, encoded.
  ({String encoded, GameDelta delta}) since(_OwnGame? before) {
    if (before == null) {
      return (
        encoded: _joinFields(fields, fields.keys),
        delta: GameDelta(revision: revision),
      );
    }
    final changed = {
      for (final MapEntry(:key, :value) in fields.entries)
        if (before.fields[key] != value) key: value,
    };
    final parts = <String, List<String>>{};
    if ((before.meme, meme) case (final held?, final now?)
        when changed.containsKey('meme')) {
      changed['meme'] = _joinFields(now, [
        for (final MapEntry(:key, :value) in now.entries)
          if (held[key] != value) key,
      ]);
      parts['meme'] = [
        for (final key in held.keys)
          if (!now.containsKey(key)) key,
      ];
    }
    return (
      encoded: _joinFields(changed, changed.keys),
      delta: GameDelta(
        revision: revision,
        base: before.revision,
        removed: [
          for (final key in before.fields.keys)
            if (!fields.containsKey(key)) key,
        ],
        parts: parts,
      ),
    );
  }
}

/// The top-level fields of [game] as JSON, each encoded once.
Map<String, String> _encodedFields(GameState game) => {
  for (final MapEntry(:key, :value) in game.toJson().entries)
    key: jsonEncode(value),
};

/// A JSON object of [keys] out of [fields].
String _joinFields(Map<String, String> fields, Iterable<String> keys) {
  final buffer = StringBuffer('{');
  var first = true;
  for (final key in keys) {
    final value = fields[key];
    if (value == null) continue;
    if (!first) buffer.write(',');
    first = false;
    buffer
      ..write(jsonEncode(key))
      ..write(':')
      ..write(value);
  }
  buffer.write('}');
  return buffer.toString();
}

/// Bridges web socket traffic and the [QuizEngineBloc].
class SocketHub {
  /// Creates a hub for [engine].
  SocketHub({
    required QuizEngineBloc engine,
    required this.serverName,
    NowMicros now = steadyNowMicros,
    void Function(ServerLogEntry entry)? onLog,
    GuestWifiCubit? guestWifi,
    this.memePictures = false,
    this.mediaGrants,
    this.limits = const RoomLimits(),
    this.joinLine = true,
    DiagnosticsCollector? diagnostics,
  }) : _engine = engine,
       _now = now,
       _onLog = onLog,
       _guestWifi = guestWifi {
    if (diagnostics != null) {
      _diagnostics = DiagnosticsPull(
        collector: diagnostics,
        game: () => _engine.state.game,
        now: now,
      );
    }
    _listenToEngine();
    _guestWifiSubscription = guestWifi?.stream.listen(_guestWifiChanged);
    _grantsSubscription = mediaGrants?.changes.listen((_) {
      _connections.values.toList().forEach(_sendGrants);
    });
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      for (final connection in _connections.values.toList()) {
        if ((connection.playerId != null ||
                connection.isSpectator ||
                connection.isCoHost) &&
            _now() - connection.lastFrameAt >
                const Duration(seconds: 35).inMicroseconds) {
          _onDisconnected(connection, reason: 'no frame for 35 s');
          unawaited(connection.closeSocket());
        }
      }
    });
  }

  /// Friendly name announced to every client; the next quiz of a lobby
  /// brings its own ([replaceEngine]).
  String serverName;

  QuizEngineBloc _engine;

  /// The technical logs of the devices (#227); `null` when nobody collects.
  DiagnosticsPull? _diagnostics;

  void _listenToEngine() {
    _diagnostics?.gameChanged(_engine.state.game);
    _knownPlayerIds = _engine.state.game.players.keys.toSet();
    _chatOnTv = _engine.state.game.chatOnTv;
    _engineSubscription = _engine.stream.listen(_broadcastState);
    _draftSubscription = _engine.draftChanges.listen(_onDraftChanged);
    _reactionSubscription = _engine.social.reactions.listen(_onReaction);
    _chatSubscription = _engine.social.chatChanges.listen(_sendChat);
    _teamChatSubscription = _engine.social.teamChatChanges.listen(
      _sendTeamChat,
    );
    _coHostSubscription = _engine.coHosts.revocations.listen((_) {
      for (final connection in _connections.values.toList()) {
        if (connection.isCoHost) {
          _reject(
            connection,
            'coHostRevoked',
            'The host withdrew the remote control.',
            close: true,
          );
        }
      }
    });
    _accessSubscription = _engine.access.stream.listen(_accessChanged);
  }

  Future<void> _stopListeningToEngine() async {
    await _engineSubscription?.cancel();
    await _draftSubscription?.cancel();
    await _reactionSubscription?.cancel();
    await _chatSubscription?.cancel();
    await _teamChatSubscription?.cancel();
    await _coHostSubscription?.cancel();
    await _accessSubscription?.cancel();
    _engineSubscription = null;
    _draftSubscription = null;
    _reactionSubscription = null;
    _chatSubscription = null;
    _teamChatSubscription = null;
    _coHostSubscription = null;
    _accessSubscription = null;
  }

  /// Hands every open connection to [next], the engine of the next quiz in
  /// the same lobby (#141, #143): players keep their identity (the next
  /// engine starts with them, see `LobbyCarry`), TVs and co-hosts stay, and
  /// every device gets the new snapshot, the chat and the new media offer.
  Future<void> replaceEngine(QuizEngineBloc next, {String? serverName}) async {
    if (identical(next, _engine)) return;
    await _stopListeningToEngine();
    _draftTimer?.cancel();
    _changedDrafts.clear();
    next.access.adoptReadCredentials(_engine.access);
    next.coHosts.adopt(_engine.coHosts);
    next.avatars.adopt(_engine.avatars);
    _engine = next;
    if (serverName != null) this.serverName = serverName;
    _listenToEngine();
    final game = next.state.game;
    for (final connection in _connections.values.toList()) {
      final id = connection.playerId;
      if (id != null && !game.players.containsKey(id)) {
        // Cannot happen with a carried lobby; never leave a ghost behind.
        connection.playerId = null;
        _reject(
          connection,
          'kicked',
          'You were removed. Joining again requires a new admission.',
          close: true,
        );
        continue;
      }
      // Every device shows the name of the quiz on stage.
      connection.send(_welcome(connection));
      if (connection.isCoHost) continue;
      if (id == null && !connection.isSpectator) continue;
      _sendSnapshot(connection);
      // Players always get the chat, TVs only when the host shows it there.
      if (id != null || _chatOnTv) {
        connection.send(ChatMessage(next.social.chat));
      }
      if (id != null) {
        // The teams start the next quiz with empty chats.
        connection.chatTeam = game.teamChatOf(id);
        connection.send(
          TeamChatMessage(next.social.teamChat(connection.chatTeam)),
        );
      }
      // Also an empty offer: it takes back the one of the last quiz.
      _sendPreload(connection, evenEmpty: true);
    }
    _sendCoHostState(next.state);
  }

  final NowMicros _now;
  final void Function(ServerLogEntry entry)? _onLog;

  /// Guest Wi-Fi shown on TV screens; only the LAN host passes one.
  /// Whether this host serves TVs the meme pictures they show (LAN only,
  /// #192).
  final bool memePictures;

  /// The encrypted media of an internet room (#228); only a relay host with
  /// a room key passes them.
  final GuestMediaGrants? mediaGrants;
  StreamSubscription<void>? _grantsSubscription;

  /// Sends [connection] its snapshot and what it may open of it.
  void _sendSnapshot(
    _Connection connection, {
    GameState? redacted,
    _SharedSnapshot? shared,
  }) {
    final snapshot = _snapshotFor(
      connection,
      redacted: redacted,
      shared: shared,
    );
    connection
      ..send(snapshot)
      ..memeView = snapshot.game.meme;
    _sendGrants(connection);
  }

  /// Grants follow the snapshot: a device never gets the key of a picture
  /// that is not in its own view.
  void _sendGrants(_Connection connection) {
    final view = connection.memeView;
    if (mediaGrants == null || view == null) return;
    final fresh = [
      for (final grant in mediaGrants!.grantsFor(view))
        if (connection.sentGrants.add(grant.blockId)) grant,
    ];
    if (fresh.isNotEmpty) connection.send(MediaGrantsMessage(fresh));
  }

  void _syncGrants() => mediaGrants?.sync(
    _engine,
    screens: _connections.values.any((connection) => connection.isSpectator),
  );

  final GuestWifiCubit? _guestWifi;
  StreamSubscription<GuestWifi?>? _guestWifiSubscription;
  final Map<String, _Connection> _connections = <String, _Connection>{};

  StreamSubscription<QuizEngineState>? _engineSubscription;
  StreamSubscription<String>? _draftSubscription;
  StreamSubscription<Reaction>? _reactionSubscription;
  StreamSubscription<List<ChatEntry>>? _chatSubscription;
  StreamSubscription<String>? _teamChatSubscription;
  StreamSubscription<void>? _coHostSubscription;

  /// Reactions collected for the next message to the TVs (#106).
  final List<Reaction> _pendingReactions = [];
  Timer? _reactionTimer;
  static const reactionInterval = Duration(milliseconds: 300);

  /// The size of the room (#152): most sockets (players, TVs and co-hosts
  /// together, a guard against floods) and the places kept for TVs and
  /// co-hosts. A host setting; the load test (`docs/performance.md`) shows
  /// what a host carries.
  RoomLimits limits;

  // ------------------------------------------------------- join line (#152) ---

  /// Joins that wait for their turn, oldest first. The order is the order
  /// of the requests; it decides nothing in the game (Rule 3 is about game
  /// events, which keep their host timestamps).
  final List<
    ({_Connection connection, String frame, bool approved, int queuedAt})
  >
  _joinLine = [];
  bool _admitting = false;

  /// Joins that were let in and wait for the host's answer (the engine, the
  /// save of the game).
  final Set<_Connection> _joining = {};

  /// Joins started before the event loop gets a turn for everything else
  /// (buzzer presses, answers, clock probes). The joins of several turns
  /// still share one save: nobody waits for the save of the turn before.
  static const joinBatchSize = 32;

  /// Whether joins wait in the line. Only the load test turns it off, to
  /// measure the join path as it was before #152.
  final bool joinLine;

  /// After this long a join that still hangs no longer counts as under way.
  static const joinStallLimit = Duration(seconds: 30);

  /// How long the room waits for its snapshot while joins are under way: a
  /// stampede changes the roster with every join, the room hears of it a few
  /// times per second instead. Bounded, so a room that keeps filling never
  /// goes without news.
  static const joinBroadcastHold = Duration(milliseconds: 250);

  /// How often waiting devices hear from the host while it is busy (a slow
  /// save): a client only gives up on silence, never on a slow host.
  static const joinLineHeartbeat = Duration(seconds: 2);

  /// What a join took lately in microseconds, from the request to the
  /// answer, for the estimate told to waiting devices; `null` before the
  /// first answer.
  int? _joinMicros;

  /// Joins that have not been answered yet (tests, diagnostics).
  int get waitingJoins => _joinLine.length + _joining.length;

  bool get _joinsUnderWay => _joinLine.isNotEmpty || _joining.isNotEmpty;

  Timer? _joinHeartbeat;

  void _queueJoin(
    _Connection connection,
    String frame, {
    required bool approved,
  }) {
    if (_joining.contains(connection)) {
      // Asked again while being let in: the answer is on its way.
      _sendJoinPlace(connection, 0);
      return;
    }
    final place = _joinLine.indexWhere(
      (entry) => identical(entry.connection, connection),
    );
    if (place >= 0) {
      // Asked again while waiting: the place stays.
      _sendJoinPlace(connection, _joining.length + place);
      return;
    }
    // The first of a quiet moment is let in at once and hears nothing.
    final ahead = waitingJoins;
    _joinLine.add((
      connection: connection,
      frame: frame,
      approved: approved,
      queuedAt: _now(),
    ));
    connection.queuedJoin = true;
    if (ahead > 0) _sendJoinPlace(connection, ahead);
    _joinHeartbeat ??= Timer.periodic(
      joinLineHeartbeat,
      (_) => _sendJoinPlaces(),
    );
    if (!_admitting) unawaited(_admitJoins());
  }

  /// Tells a waiting device how many joins are [ahead] of it and what a join
  /// takes at the moment.
  void _sendJoinPlace(_Connection connection, int ahead) {
    final took = _joinMicros;
    connection.send(
      JoinQueuedMessage(
        position: ahead + 1,
        waitMillis: took == null ? null : took ~/ 1000,
      ),
    );
  }

  /// Everybody who waits hears that the host is alive.
  void _sendJoinPlaces() {
    var ahead = 0;
    for (final connection in _joining) {
      if (_connections.containsKey(connection.id)) {
        _sendJoinPlace(connection, ahead++);
      }
    }
    // Gone meanwhile: no place in the line.
    _joinLine.removeWhere(
      (entry) => !_connections.containsKey(entry.connection.id),
    );
    for (final entry in _joinLine) {
      _sendJoinPlace(entry.connection, ahead++);
    }
  }

  /// Lets the waiting joins in, a few per turn of the event loop, until the
  /// line is empty.
  Future<void> _admitJoins() async {
    if (_admitting) return;
    _admitting = true;
    try {
      while (_joinLine.isNotEmpty) {
        final count = _joinLine.length < joinBatchSize
            ? _joinLine.length
            : joinBatchSize;
        final batch = _joinLine.sublist(0, count);
        _joinLine.removeRange(0, count);
        for (final entry in batch) {
          unawaited(_admitJoin(entry));
        }
        // Everything else that arrived meanwhile goes first.
        await Future<void>.delayed(Duration.zero);
      }
    } finally {
      _admitting = false;
    }
  }

  Future<void> _admitJoin(
    ({_Connection connection, String frame, bool approved, int queuedAt}) entry,
  ) async {
    final connection = entry.connection;
    _joining.add(connection);
    try {
      // A join that hangs (an engine that never answers) must not count as
      // under way for good.
      await _onFrame(
        connection,
        entry.frame,
        approved: entry.approved,
        admitted: true,
      ).timeout(joinStallLimit);
      final took = _now() - entry.queuedAt;
      final known = _joinMicros;
      // Smoothed: one slow save should not scare everybody who waits.
      _joinMicros = known == null ? took : (known * 3 + took) ~/ 4;
    } on Object {
      // One broken join never stops the others.
      _log(ServerLogLevel.warning, 'Socket ${connection.id}: join failed.');
    } finally {
      _joining.remove(connection);
      connection.queuedJoin = false;
      if (!_joinsUnderWay) {
        _joinHeartbeat?.cancel();
        _joinHeartbeat = null;
        _releaseBroadcast();
      }
    }
  }

  /// A change of the state while joins are under way: sent when they are
  /// answered, at the latest after [joinBroadcastHold].
  Timer? _broadcastHold;

  /// Whether a change waits for [_broadcastHold].
  bool _broadcastHeld = false;

  /// When the last held snapshot was released.
  int _broadcastReleasedAt = -1 << 62;

  void _releaseBroadcast() {
    _broadcastHold?.cancel();
    _broadcastHold = null;
    if (!_broadcastHeld) return;
    _broadcastHeld = false;
    _broadcastReleasedAt = _now();
    if (_connections.isNotEmpty) _scheduleBroadcast();
  }

  /// Sockets that are or may become a player device: joined, waiting for
  /// the host's admission or browsing the lobby. [except] is left out.
  int _playerSockets({_Connection? except}) {
    var count = 0;
    for (final connection in _connections.values) {
      if (identical(connection, except)) continue;
      if (connection.playerId != null ||
          connection.isLobby ||
          connection.pendingJoin != null) {
        count++;
      }
    }
    return count;
  }

  /// Whether [connection] may take a player place now. A device that
  /// already holds one keeps it, and a returning player takes over the
  /// place of the own stale socket ([resumePlayerId]).
  bool _hasPlayerPlace(_Connection connection, {String? resumePlayerId}) {
    var taken = _playerSockets(except: connection);
    if (resumePlayerId != null &&
        _connections.values.any(
          (other) =>
              !identical(other, connection) && other.playerId == resumePlayerId,
        )) {
      taken--;
    }
    return taken < limits.players;
  }

  String get _roomFullMessage =>
      'Der Raum ist voll (höchstens ${limits.devices} Geräte inklusive TVs). Frag die Spielleitung, ob ein Gerät den Raum verlassen kann.';

  /// Tells a player device that every player place is taken; the places
  /// left are kept for TVs and co-hosts.
  void _refusePlayerPlace(_Connection connection) {
    _log(
      ServerLogLevel.warning,
      'Room full: refused a player beyond ${limits.players} player devices '
      '(${limits.reservedScreens} of ${limits.devices} places are kept for TVs and co-hosts).',
    );
    _reject(connection, 'roomFull', _roomFullMessage, close: true);
  }

  bool _chatOnTv = false;

  /// Players whose team still has to learn about a changed draft.
  final Set<String> _changedDrafts = {};
  Timer? _draftTimer;

  /// Collects the drafts of fast typing players into one message per team.
  static const draftInterval = Duration(milliseconds: 120);
  StreamSubscription<SessionAccessState>? _accessSubscription;
  int _codeWindowStart = 0;
  int _failedCodes = 0;
  var _nextConnectionId = 0;
  Map<String, String> get _resumeTokens => _engine.resumeTokenHashes;
  final Map<String, String> _activeTokens = {};
  final Set<String> _pendingPlayerIds = {};
  Set<String> _knownPlayerIds = {};
  int _broadcastRevision = 0;

  /// Snapshots go out at most this often (#121): the first change at once,
  /// changes during the interval together at its end. A round of answers
  /// from a hundred players then costs a handful of broadcasts instead of a
  /// hundred; order and fairness follow the host timestamps, never the
  /// moment a snapshot leaves.
  static const broadcastInterval = Duration(milliseconds: 40);
  int _lastBroadcastAt = -1 << 62;
  Timer? _broadcastTimer;

  void _scheduleBroadcast() {
    final revision = ++_broadcastRevision;
    if (_broadcastTimer != null) return;
    final wait = _lastBroadcastAt + broadcastInterval.inMicroseconds - _now();
    if (wait <= 0) {
      _lastBroadcastAt = _now();
      unawaited(_broadcastCommitted(revision));
      return;
    }
    _broadcastTimer = Timer(Duration(microseconds: wait), () {
      _broadcastTimer = null;
      _lastBroadcastAt = _now();
      unawaited(_broadcastCommitted(_broadcastRevision));
    });
  }

  Timer? _heartbeatTimer;

  /// Number of open sockets.
  int get connectionCount => _connections.length;

  DeviceCheckStatus? _deviceCheck;
  var _deviceCheckCount = 0;

  /// The running device check (technical check), or `null`.
  DeviceCheckStatus? get deviceCheck => _deviceCheck;

  /// Asks every player device to confirm itself by a tap and every TV to
  /// show (and confirm) the check. Replaces a running check; never touches
  /// the game state.
  DeviceCheckStatus startDeviceCheck() {
    final check = DeviceCheckStatus(
      id: 'check-${++_deviceCheckCount}-${_now()}',
      startedAtMicros: _now(),
    );
    _deviceCheck = check;
    for (final connection in _connections.values) {
      _sendDeviceCheck(connection);
    }
    return check;
  }

  /// Ends the device check on every player device and TV.
  void stopDeviceCheck() {
    if (_deviceCheck == null) return;
    _deviceCheck = null;
    for (final connection in _connections.values) {
      if (connection.playerId != null || connection.isSpectator) {
        connection.send(const DeviceCheckMessage(null));
      }
    }
  }

  void _sendDeviceCheck(_Connection connection) {
    final check = _deviceCheck;
    if (check == null) return;
    if (connection.isSpectator) {
      // A TV keeps showing the check until it ends.
      connection.send(DeviceCheckMessage(check.id));
      return;
    }
    if (connection.playerId == null ||
        check.confirmedPlayerIds.contains(connection.playerId)) {
      return;
    }
    connection.send(DeviceCheckMessage(check.id));
  }

  /// Liveness of every joined socket (players, TVs, lobby browsers).
  List<ConnectionHealth> get connectionHealth {
    final now = _now();
    return [
      for (final connection in _connections.values)
        if (connection.playerId != null ||
            connection.isSpectator ||
            connection.isLobby)
          ConnectionHealth(
            role: connection.playerId != null
                ? ConnectionRole.player
                : connection.isSpectator
                ? ConnectionRole.spectator
                : ConnectionRole.lobby,
            playerId: connection.playerId,
            silentForMicros: now - connection.lastFrameAt,
          ),
    ];
  }

  /// The shelf handler that performs the web socket upgrade.
  Handler get handler => createSocketUpgradeHandler(
    (WebSocketChannel channel, String? protocol) => _onConnected(channel),
  );

  /// Attaches an isolated transport, including a virtual relay connection.
  /// With [sendSpliced] snapshots whose game is shared by many connections
  /// arrive in parts (see [SplicedFrame]).
  void attach({
    required Stream<dynamic> stream,
    required void Function(String) send,
    required Future<void> Function() close,
    void Function(SplicedFrame frame)? sendSpliced,
  }) => _attach(stream, send, close, sendSpliced: sendSpliced);

  /// Closes every socket and stops listening to the engine.
  Future<void> close() async {
    _heartbeatTimer?.cancel();
    _diagnostics?.dispose();
    _broadcastTimer?.cancel();
    await _guestWifiSubscription?.cancel();
    await _grantsSubscription?.cancel();
    await _stopListeningToEngine();
    _draftTimer?.cancel();
    _reactionTimer?.cancel();
    _joinLine.clear();
    _joining.clear();
    _joinHeartbeat?.cancel();
    _broadcastHold?.cancel();
    final connections = _connections.values.toList(growable: false);
    _connections.clear();
    for (final connection in connections) {
      connection.send(
        const ProtocolErrorMessage(
          code: 'hostClosed',
          message:
              'The host has closed this room. Join a new room to continue.',
        ),
      );
      _engine.access.revokeReadCredential(connection.id);
      connection.handshakeTimeout?.cancel();
      connection.identityRetry?.cancel();
      _engine.access.forget(connection.id);
      await connection.subscription?.cancel();
      await connection.closeSocket();
    }
  }

  // --------------------------------------------------------------- internals ---

  void _onConnected(WebSocketChannel channel) {
    _attach(channel.stream, (frame) => channel.sink.add(frame), () async {
      await channel.sink.close();
    });
  }

  void _attach(
    Stream<dynamic> stream,
    void Function(String) send,
    Future<void> Function() close, {
    void Function(SplicedFrame frame)? sendSpliced,
  }) {
    if (_connections.length >= limits.devices) {
      // Said out loud: a guest otherwise only sees a dropped connection, the
      // host nothing at all (#121).
      _log(
        ServerLogLevel.warning,
        'Room full: refused a device beyond ${limits.devices} connections.',
      );
      try {
        send(
          ProtocolErrorMessage(
            code: 'roomFull',
            message: _roomFullMessage,
          ).encode(),
        );
      } on Object {
        // The socket may already be gone.
      }
      close();
      return;
    }
    final connection = _Connection(
      id: 'conn-${_nextConnectionId++}',
      sendFrame: send,
      closeSocket: close,
      sendSpliced: sendSpliced,
    );
    connection.lastFrameAt = _now();
    _connections[connection.id] = connection;
    _log(ServerLogLevel.info, 'Socket ${connection.id} connected.');

    connection.send(_welcome(connection));

    connection.subscription = stream.listen(
      (Object? frame) => _onFrame(connection, frame),
      onDone: () => _onDisconnected(connection, reason: 'closed by the device'),
      onError: (Object error) {
        _log(
          ServerLogLevel.warning,
          'Socket ${connection.id}: transport error.',
        );
        _onDisconnected(connection, reason: 'transport error');
      },
      cancelOnError: true,
    );
    connection.handshakeTimeout = Timer(const Duration(seconds: 15), () {
      if (connection.playerId == null &&
          !connection.isSpectator &&
          !connection.isCoHost &&
          !connection.isLobby &&
          !connection.queuedJoin &&
          connection.pendingJoin == null) {
        _onDisconnected(connection, reason: 'no join within 15 s');
        connection.closeSocket();
      }
    });
  }

  Future<void> _onFrame(
    _Connection connection,
    Object? frame, {
    bool approved = false,
    bool admitted = false,
  }) async {
    if (!_connections.containsKey(connection.id)) return;
    final identity = connection.playerId;
    if (identity != null &&
        (!_resumeTokens.containsKey(identity) ||
            _engine.access.state.bannedPlayerIds.contains(identity))) {
      _reject(
        connection,
        'kicked',
        'You were removed from this session.',
        close: true,
      );
      return;
    }
    if (frame is! String ||
        frame.length > 65536 ||
        utf8.encode(frame).length > 65536) {
      _onDisconnected(connection, reason: 'frame too large');
      connection.closeSocket();
      return;
    }
    final now = _now();
    connection.lastFrameAt = now;
    if (now - connection.windowStart >= 1000000) {
      connection.windowStart = now;
      connection.frames = 0;
    }
    if (++connection.frames > 60) {
      _onDisconnected(connection, reason: 'more than 60 frames per second');
      connection.closeSocket();
      return;
    }

    final ClientMessage message;
    try {
      message = ClientMessage.decode(frame);
    } on Object {
      connection.send(
        const ProtocolErrorMessage(
          code: 'badRequest',
          message: 'Invalid message.',
        ),
      );
      return;
    }

    switch (message) {
      case JoinRequest(
        :final name,
        :final teamId,
        :final newTeamName,
        :final resumePlayerId,
        :final resumeToken,
        :final clockOffsetMicros,
        :final roundTripMicros,
      ):
        if (connection.playerId != null || connection.isSpectator) {
          connection.send(
            const ProtocolErrorMessage(
              code: 'alreadyJoined',
              message: 'This connection has already joined.',
            ),
          );
          return;
        }
        if (connection.pendingJoin != null) {
          connection.send(
            AdmissionPendingMessage(avatars: _engine.state.game.allowAvatars),
          );
          return;
        }
        connection.snapshotDeltas = message.snapshotDeltas;
        connection.partDeltas = message.partDeltas;
        // One after the other (#152): a join that is not its turn yet waits
        // in the line and is replayed by `_admitJoins`.
        if (!admitted && joinLine) {
          _queueJoin(connection, frame, approved: approved);
          return;
        }
        final game = _engine.state.game;
        final policy = _engine.access.state;
        if (resumePlayerId == null && resumeToken != null) {
          _reject(
            connection,
            'invalidResume',
            'Diese Spieler-Sitzung ist nicht mehr verfügbar. Bitte neu beitreten.',
          );
          return;
        }
        if (resumePlayerId != null &&
            policy.bannedPlayerIds.contains(resumePlayerId)) {
          _reject(
            connection,
            'banned',
            'This participant is banned for this session.',
            close: true,
          );
          return;
        }
        if (newTeamName != null &&
            game.recoveryPaused &&
            _engine.recoveryPlayerIds.isNotEmpty) {
          connection.send(
            const ProtocolErrorMessage(
              code: 'invalidTeam',
              message: 'During recovery, choose an existing team. The host can reassign your original identity.',
            ),
          );
          return;
        }
        if ((resumePlayerId == null &&
                game.players.length + _pendingPlayerIds.length >=
                    limits.roster) ||
            roundTripMicros < 0 ||
            roundTripMicros > 30000000) {
          connection.send(
            const ProtocolErrorMessage(
              code: 'joinLimit',
              message: 'The roster is full or the clock handshake is invalid. Ask the host to remove unused players.',
            ),
          );
          return;
        }
        final playerName = cleanDisplayName(name);
        final teamName = newTeamName == null
            ? null
            : cleanDisplayName(newTeamName);
        final nameProblem =
            displayNameProblem(playerName) ??
            (teamName == null ? null : displayNameProblem(teamName));
        if (nameProblem != null || (teamName != null && teamId != null)) {
          connection.send(
            ProtocolErrorMessage(
              code: 'invalidName',
              message:
                  nameProblem?.message ??
                  'Choose an existing team or create one.',
            ),
          );
          return;
        }
        if (teamName != null &&
            (!game.allowTeamCreation || game.meme != null) &&
            !game.players.containsKey(resumePlayerId)) {
          connection.send(
            const ProtocolErrorMessage(
              code: 'teamCreationDisabled',
              message: 'Der Spielleiter hat das Erstellen neuer Teams ausgeschaltet. Wähle ein bestehendes Team.',
            ),
          );
          return;
        }
        final returning = game.players[resumePlayerId];
        if (resumePlayerId != null &&
            (returning == null ||
                resumeToken == null ||
                _resumeTokens[resumePlayerId] !=
                    hashResumeToken(resumeToken))) {
          connection.send(
            const ProtocolErrorMessage(
              code: 'invalidResume',
              message: 'Diese Spieler-Sitzung ist nicht mehr verfügbar. Bitte neu beitreten.',
            ),
          );
          return;
        }
        if (returning == null) {
          if (policy.locked) {
            _reject(
              connection,
              'lobbyLocked',
              'The lobby is locked. Existing players can still reconnect.',
            );
            return;
          }
          if (!_checkCode(connection, message.joinCode)) return;
        }
        if (returning == null &&
            ((teamId != null && !game.teams.containsKey(teamId)) ||
                (game.poker != null &&
                    teamId == null &&
                    newTeamName == null))) {
          connection.send(
            const ProtocolErrorMessage(
              code: 'invalidTeam',
              message: 'Choose an available team or create a new one.',
            ),
          );
          return;
        }
        // Players never take the places kept for TVs and co-hosts (#152).
        if (!_hasPlayerPlace(
          connection,
          resumePlayerId: returning == null ? null : resumePlayerId,
        )) {
          _refusePlayerPlace(connection);
          return;
        }
        final createdTeam = newTeamName == null
            ? null
            : Team(
                id: newId('team'),
                name: teamName!,
                colorValue: TeamColor.forIndex(game.teams.length).argb,
              );
        if (createdTeam != null &&
            resumePlayerId != null &&
            game.players.containsKey(resumePlayerId)) {
          connection.send(
            const ProtocolErrorMessage(
              code: 'invalidTeam',
              message: 'A returning player cannot create another team.',
            ),
          );
          return;
        }
        if (returning == null && policy.requireApproval && !approved) {
          connection.pendingJoin = message;
          connection.isLobby = false;
          connection.handshakeTimeout?.cancel();
          _engine.access.request(
            connection.id,
            playerName,
            teamName: teamName ?? game.teams[teamId]?.name,
            newTeam: teamName != null,
          );
          connection.send(
            AdmissionPendingMessage(avatars: _engine.state.game.allowAvatars),
          );
          return;
        }
        final playerId = resumePlayerId ?? newId('player');
        // Retire a stale socket before assigning its identity to the new one.
        for (final old in _connections.values.toList()) {
          if (old.playerId != playerId) continue;
          old.send(
            const ProtocolErrorMessage(
              code: 'sessionReplaced',
              message: 'Deine Sitzung wurde auf einem anderen Fenster oder Gerät fortgesetzt.',
            ),
          );
          old.playerId = null;
          _engine.access.revokeReadCredential(old.id);
          old.handshakeTimeout?.cancel();
          _connections.remove(old.id);
          _diagnostics?.left(old.id);
          _log(
            ServerLogLevel.info,
            'Socket ${old.id} was replaced by ${connection.id}.',
          );
          old.subscription?.cancel();
          old.closeSocket();
        }
        final token = returning != null
            ? resumeToken!
            : base64UrlEncode(
                List<int>.generate(32, (_) => Random.secure().nextInt(256)),
              );
        _resumeTokens[playerId] = hashResumeToken(token);
        _activeTokens[playerId] = token;
        connection.playerId = playerId;
        connection.isLobby = false;
        message.reportsReady
            ? _engine.readyReporters.add(playerId)
            : _engine.readyReporters.remove(playerId);
        if (returning == null) _pendingPlayerIds.add(playerId);
        final joined = returning?.isConnected == true
            ? null
            : _engine.stream.firstWhere(
                (s) => s.game.players[playerId]?.isConnected == true,
              );
        _engine.add(
          PlayerJoinedEvent(
            Player(
              id: playerId,
              name: returning?.name ?? playerName,
              teamId: returning?.teamId ?? createdTeam?.id ?? teamId,
              clockOffsetMicros: clockOffsetMicros,
              roundTripMicros: roundTripMicros,
            ),
            createdTeam: createdTeam,
          ),
        );
        if (joined != null) {
          await joined;
        } else {
          await Future<void>.delayed(Duration.zero);
        }
        try {
          await _engine.persistRecovery?.call();
        } on Object {
          connection.send(
            const ProtocolErrorMessage(
              code: 'recoveryUnavailable',
              message: 'Joining could not be saved. Ask the host to retry recovery storage.',
            ),
          );
          _onDisconnected(connection, reason: 'the join was not saved');
          await connection.closeSocket();
          return;
        }
        if (!_connections.containsKey(connection.id) ||
            connection.playerId != playerId) {
          return;
        }
        connection.send(
          JoinAcceptedMessage(
            playerId: playerId,
            hostTimeMicros: _now(),
            resumeToken: token,
            accessToken: _engine.access.issueReadCredential(connection.id),
            avatars: true,
          ),
        );
        _sendSnapshot(connection);
        _sendPreload(connection);
        _sendDeviceCheck(connection);
        if (_engine.social.chat.isNotEmpty) {
          connection.send(ChatMessage(_engine.social.chat));
        }
        connection.chatTeam = null;
        _syncTeamChat(connection);
        _log(
          ServerLogLevel.info,
          'Participant $playerId ${returning == null ? 'joined' : 'is back'} '
          'on socket ${connection.id}.',
        );
        _diagnostics?.entered(
          connection.id,
          playerId,
          DiagnosticRole.player,
          logId: message.diagnosticLog,
          name: _engine.state.game.players[playerId]?.name,
          send: connection.send,
        );

      case LobbyRequest():
        if (connection.playerId != null || connection.isSpectator) return;
        if (connection.pendingJoin != null) {
          connection.send(
            AdmissionPendingMessage(avatars: _engine.state.game.allowAvatars),
          );
          return;
        }
        if (!connection.isLobby && !_hasPlayerPlace(connection)) {
          _refusePlayerPlace(connection);
          return;
        }
        connection.isLobby = true;
        connection.send(_lobbySnapshot());

      case RenameTeamMessage(:final name):
        final player = _engine.state.game.players[connection.playerId];
        if (player?.teamId == null || connection.isSpectator) {
          connection.send(
            const ProtocolErrorMessage(
              code: 'notInTeam',
              message: 'Join a team before renaming it.',
            ),
          );
          return;
        }
        final cleaned = cleanDisplayName(name);
        if (displayNameProblem(cleaned) case final problem?) {
          connection.send(
            ProtocolErrorMessage(code: 'invalidName', message: problem.message),
          );
          return;
        }
        final game = _engine.state.game;
        final team = game.teams[player!.teamId]!;
        if (cleaned == team.name) return;
        if (game.teamRenameBlock(team.id, _engine.hostNowMicros)
            case final block?) {
          connection.send(
            ProtocolErrorMessage(code: block.code, message: block.message),
          );
          return;
        }
        _engine.add(RenameTeamEvent(playerId: player.id, name: cleaned));
        _log(
          ServerLogLevel.info,
          'Team ${team.id} renamed by participant ${player.id}.',
        );

      case MemeMessage(:final action):
        final playerId = connection.playerId;
        if (playerId == null || connection.isSpectator) return;
        _engine.add(memeEventOf(playerId, action));
      case VoteMessage(:final entryId):
        final playerId = connection.playerId;
        if (playerId == null || connection.isSpectator) return;
        _engine.add(CastVoteEvent(playerId: playerId, entryId: entryId));
      case AvatarMessage(:final data):
        if (connection.isSpectator || ++connection.avatarChanges > 30) return;
        // Never in the server log, neither the picture nor its refusal.
        Uint8List? bytes;
        if (data != null) {
          try {
            bytes = base64Decode(data);
          } on FormatException {
            return;
          }
        }
        if (connection.playerId case final playerId?) {
          _engine.setAvatar(playerId, bytes);
        } else if (connection.pendingJoin != null &&
            _engine.state.game.allowAvatars) {
          final valid =
              bytes == null ||
              PlayerAvatars().store(connection.id, bytes) != null;
          if (valid) _engine.access.showAvatar(connection.id, bytes);
        }
      case WarmupPressMessage(:final hostTimestampMicros):
        final playerId = connection.playerId;
        if (playerId == null || connection.isSpectator) return;
        _engine.add(
          WarmupPressEvent(
            playerId: playerId,
            hostTimestampMicros: hostTimestampMicros,
            synced:
                _engine.state.game.players[playerId]?.isClockSynced ?? false,
          ),
        );
      case DuelPressMessage(:final signalAtMicros, :final hostTimestampMicros):
        final playerId = connection.playerId;
        if (playerId == null || connection.isSpectator) return;
        _engine.add(
          DuelPressEvent(
            playerId: playerId,
            signalAtMicros: signalAtMicros,
            hostTimestampMicros: hostTimestampMicros,
          ),
        );
      case BuzzerReadyMessage(:final run):
        final playerId = connection.playerId;
        if (playerId == null || connection.isSpectator) return;
        _engine.add(BuzzerReadyEvent(playerId: playerId, run: run));
      case RateQuestionMessage(:final questionId, :final up):
        final playerId = connection.playerId;
        if (playerId == null || connection.isSpectator) return;
        _engine.add(
          RateQuestionEvent(playerId: playerId, questionId: questionId, up: up),
        );
      case UploadChunkMessage(
        :final uploadId,
        :final index,
        :final count,
        :final mimeType,
        :final data,
      ):
        final playerId = connection.playerId;
        if (playerId == null ||
            count < 1 ||
            count > UploadChunkMessage.maxChunks ||
            index < 0 ||
            index >= count ||
            data.length > UploadChunkMessage.chunkChars) {
          return;
        }
        if (!connection.uploads.containsKey(uploadId) &&
            connection.uploads.length >= 2) {
          connection.uploads.remove(connection.uploads.keys.first);
        }
        final pieces = connection.uploads.putIfAbsent(
          uploadId,
          () => List<String?>.filled(count, null),
        );
        if (pieces.length != count) return;
        pieces[index] = data;
        if (pieces.any((piece) => piece == null)) return;
        connection.uploads.remove(uploadId);
        MediaAsset? asset;
        try {
          asset = _engine.storeCreativeUpload(
            playerId,
            base64Decode(pieces.join()),
            mimeType,
          );
        } on FormatException {
          asset = null;
        }
        // Never in the server log: only the id goes back.
        connection.send(
          UploadDoneMessage(uploadId: uploadId, assetId: asset?.id),
        );
      case DiagnosticsChunkMessage():
        _diagnostics?.receive(connection.id, message);
      case CoHostRequest(:final token):
        if (connection.playerId != null ||
            connection.isSpectator ||
            connection.isCoHost) {
          return;
        }
        if (!_engine.coHosts.accepts(token)) {
          _reject(
            connection,
            'coHostDenied',
            'This remote control link is no longer valid.',
            close: true,
          );
          return;
        }
        connection.isCoHost = true;
        connection.handshakeTimeout?.cancel();
        _engine.coHosts.connected(
          connection.id,
          DateTime.fromMicrosecondsSinceEpoch(_now(), isUtc: true),
        );
        connection.send(CoHostAcceptedMessage(_engine.coHosts.rights));
        connection.send(
          CoHostSnapshotMessage(game: _engine.state.game.coHostView()),
        );
        _log(ServerLogLevel.info, 'Co-host ${connection.id} connected.');
        _diagnostics?.entered(
          connection.id,
          connection.id,
          DiagnosticRole.coHost,
          logId: message.diagnosticLog,
          send: connection.send,
        );
      case CoHostCommandMessage(:final command):
        if (!connection.isCoHost) return;
        if (!command.allowedWith(_engine.coHosts.rights)) {
          connection.send(
            const ProtocolErrorMessage(
              code: 'coHostRights',
              message: 'The host did not allow this.',
            ),
          );
          return;
        }
        // The same events as the host's own buttons, in the engine's order.
        if (command.toEvent(_engine.state.game) case final event?) {
          _engine.add(event);
        }
      case WatchRequest(:final joinCode):
        if (connection.playerId != null ||
            connection.isLobby ||
            connection.pendingJoin != null) {
          return;
        }
        connection.snapshotDeltas = message.snapshotDeltas;
        if (!_engine.access.state.allowSpectators) {
          _reject(
            connection,
            'spectatorsDisabled',
            'Spectator access is disabled by the host.',
            close: true,
          );
          return;
        }
        if (!_checkCode(connection, joinCode)) return;
        // Spectators are deliberately anonymous: no roster entry, no clock
        // sync and no way to submit, so a TV can never influence a round.
        connection.isSpectator = true;
        connection.spectatorCodeHash = _engine.access.state.codeHash;
        connection.send(
          WatchAcceptedMessage(
            accessToken: _engine.access.issueReadCredential(
              connection.id,
              spectator: true,
            ),
            memePictures: memePictures,
          ),
        );
        _sendSnapshot(connection);
        _syncGrants();
        _sendPreload(connection);
        _sendDeviceCheck(connection);
        if (_engine.publishedGame.chatOnTv && _engine.social.chat.isNotEmpty) {
          connection.send(ChatMessage(_engine.social.chat));
        }
        if (_guestWifi case final guestWifi?) {
          // Also sent when empty, so a reconnecting TV drops a stale code.
          connection.send(GuestWifiMessage(guestWifi.state));
        }
        _log(ServerLogLevel.info, 'Spectator ${connection.id} is watching.');
        _diagnostics?.entered(
          connection.id,
          connection.id,
          DiagnosticRole.tv,
          logId: message.diagnosticLog,
          send: connection.send,
        );

      case SyncPing(:final clientSentAtMicros):
        // Stamped last so that parsing cost is not attributed to the network.
        connection.send(
          SyncPong(
            clientSentAtMicros: clientSentAtMicros,
            hostTimeMicros: _now(),
          ),
        );

      case ClockReport(
        :final clockOffsetMicros,
        :final roundTripMicros,
        :final jitterMicros,
      ):
        if (roundTripMicros < 0 || roundTripMicros > 30000000) return;
        final playerId = connection.playerId;
        if (playerId == null) return;
        _engine.add(
          TimeSyncEvent(
            playerId: playerId,
            clockOffsetMicros: clockOffsetMicros,
            roundTripMicros: roundTripMicros,
            clockUnsure: jitterMicros > ClockSyncEstimator.unsureAboveMicros,
          ),
        );

      case SubmissionMessage(:final submission):
        final playerId = connection.playerId;
        if (playerId == null) {
          connection.send(
            const ProtocolErrorMessage(
              code: 'notJoined',
              message: 'Send a join request before submitting.',
            ),
          );
          return;
        }
        // Never trust the client's self reported identity.
        final trusted = submission.withPlayerId(playerId);
        final now = _now();
        final startedAt = _engine.state.game.round.startedAtHostMicros;
        if (trusted.hostTimestampMicros > now + 250000 ||
            trusted.hostTimestampMicros < now - 30000000 ||
            (startedAt != null && trusted.hostTimestampMicros < startedAt) ||
            // Before the buzzer opened (#231): the device may press again.
            trusted is BuzzerPress &&
                _engine.state.game.round.buzzerHeldAt(
                  trusted.hostTimestampMicros,
                )) {
          connection.send(
            const ProtocolErrorMessage(
              code: 'invalidTimestamp',
              message: 'Submission timestamp is outside the current round. Resync your clock.',
            ),
          );
          return;
        }
        switch (trusted) {
          case MultipleChoiceAnswer() ||
              ShortAnswer() ||
              OrderingAnswer() ||
              MatchingAnswer() ||
              LocationAnswer() ||
              ImagePinAnswer() ||
              CreativeAnswer() ||
              EstimationAnswer() ||
              TrueFalseAnswer():
            _engine.add(SubmitAnswerEvent(trusted));
          case BuzzerPress():
            _engine.add(BuzzerPressEvent(trusted));
          case VerbalAnswer():
            // Only the host records spoken answers; clients cannot send one.
            return;
        }

      case DraftMessage(:final draft):
        final playerId = connection.playerId;
        if (playerId == null || connection.isSpectator) return;
        // Never trust the client's self reported identity. Too many drafts
        // are dropped; the client repeats its last state.
        if (!connection.allowsDraft(_now())) return;
        _engine.add(UpdateDraftEvent(draft.withPlayerId(playerId)));

      case JeopardyPickMessage(:final questionId):
        final id = connection.playerId;
        if (id == null || connection.isSpectator) return;
        _engine.add(SelectJeopardyCellEvent(questionId, playerId: id));
      case DailyDoubleWagerMessage(:final questionId, :final wager):
        final id = connection.playerId;
        if (id == null || connection.isSpectator) return;
        _engine.add(
          PlaceDailyDoubleWagerEvent(
            wager,
            playerId: id,
            questionId: questionId,
          ),
        );
      case UseJokerMessage(
        :final roundStartedAt,
        :final jokerId,
        :final targetTeamId,
      ):
        final playerId = connection.playerId;
        if (playerId == null || connection.isSpectator) return;
        _engine.add(
          UseJokerEvent(
            jokerId: jokerId,
            playerId: playerId,
            targetTeamId: targetTeamId,
            roundStartedAt: roundStartedAt,
          ),
        );
      case PokerWagerMessage(
        :final questionId,
        :final roundStartedAt,
        :final wager,
      ):
        final playerId = connection.playerId;
        if (playerId == null || connection.isSpectator) return;
        _engine.add(
          PlacePokerWagerEvent(
            playerId: playerId,
            questionId: questionId,
            roundStartedAt: roundStartedAt,
            wager: wager,
          ),
        );

      case ReactionMessage(:final reaction):
        final playerId = connection.playerId;
        if (playerId == null || connection.isSpectator) return;
        if (_engine.react(playerId, reaction) case final refusal?) {
          connection.send(
            ProtocolErrorMessage(
              code: refusal.name,
              message: 'Reaction not accepted.',
            ),
          );
        }
      case ChatPostMessage(:final text):
        final playerId = connection.playerId;
        if (playerId == null || connection.isSpectator) return;
        if (_engine.postChat(playerId, text) case final refusal?) {
          connection.send(
            ProtocolErrorMessage(
              code: refusal.name,
              message: 'Chat message not accepted.',
            ),
          );
        }
      case TeamChatPostMessage(:final text):
        final playerId = connection.playerId;
        if (playerId == null || connection.isSpectator) return;
        if (_engine.postChat(playerId, text, toTeam: true)
            case final refusal?) {
          connection.send(
            ProtocolErrorMessage(
              code: refusal.name,
              message: 'Team message not accepted.',
            ),
          );
        }

      case DeviceCheckReply(:final checkId):
        final playerId = connection.playerId;
        final check = _deviceCheck;
        if (check == null || check.id != checkId) return;
        if (connection.isSpectator) {
          _deviceCheck = check.confirmScreen(connection.id);
        } else if (playerId != null) {
          _deviceCheck = check.confirm(playerId);
        }

      case MediaBlockedReport(:final blocked):
        if (!connection.isSpectator) return;
        _engine.mediaScreens.report(connection.id, blocked: blocked);

      case MediaPreloadReport(:final status):
        final playerId = connection.playerId;
        if (!connection.isSpectator && playerId == null) return;
        _engine.mediaPreloadStatuses.report(
          connection.id,
          name: connection.isSpectator
              ? 'TV'
              : _engine.publishedGame.players[playerId]?.name ?? playerId!,
          tv: connection.isSpectator,
          status: status,
        );

      case LeaveNotice():
        _onDisconnected(connection, reason: 'left on purpose');
        connection.closeSocket();

      case SnapshotResyncRequest():
        if (!connection.snapshotDeltas) return;
        connection.rosterRevision = null;
        connection.gameRevision = null;
        connection.ownGame = null;
        _log(
          ServerLogLevel.warning,
          'Socket ${connection.id} asked for the whole game again.',
        );
        if (connection.playerId != null || connection.isSpectator) {
          _sendSnapshot(connection);
        }
    }
  }

  void _onDisconnected(_Connection connection, {String? reason}) {
    if (_connections.remove(connection.id) == null) return;
    _diagnostics?.left(connection.id);
    _engine.access.revokeReadCredential(connection.id);
    _engine.mediaScreens.report(connection.id, blocked: false);
    _engine.mediaPreloadStatuses.remove(connection.id);
    connection.handshakeTimeout?.cancel();
    connection.identityRetry?.cancel();
    connection.subscription?.cancel();
    _engine.access.forget(connection.id);
    if (connection.isCoHost) _engine.coHosts.disconnected(connection.id);
    final playerId = connection.playerId;
    if (playerId != null &&
        !_connections.values.any((c) => c.playerId == playerId)) {
      _engine.add(PlayerLeftEvent(playerId));
    }
    _log(
      ServerLogLevel.info,
      'Socket ${connection.id} disconnected${reason == null ? '' : ' ($reason)'}.',
    );
  }

  void _onReaction(Reaction reaction) {
    _pendingReactions.add(reaction);
    _reactionTimer ??= Timer(reactionInterval, () {
      _reactionTimer = null;
      final reactions = List.of(_pendingReactions);
      _pendingReactions.clear();
      // Anonymous: nothing tells who reacted. TVs and players (#131) get
      // the same bundle.
      for (final connection in _connections.values.toList()) {
        if (connection.isSpectator || connection.playerId != null) {
          connection.send(ReactionsMessage(reactions));
        }
      }
    });
  }

  /// The chat to the players, and to the TVs when the host shows it there.
  void _sendChat(List<ChatEntry> entries) {
    final onTv = _engine.state.game.chatOnTv;
    for (final connection in _connections.values.toList()) {
      if (connection.isSpectator ? onTv : connection.playerId != null) {
        connection.send(ChatMessage(entries));
      }
    }
  }

  /// A team's chat to its connected members, and to nobody else (#189).
  void _sendTeamChat(String teamId) {
    final game = _engine.state.game;
    final message = TeamChatMessage(_engine.social.teamChat(teamId));
    for (final connection in _connections.values.toList()) {
      final id = connection.playerId;
      if (id == null || connection.isSpectator || connection.isCoHost) continue;
      if (game.teamChatOf(id) != teamId) continue;
      connection
        ..chatTeam = teamId
        ..send(message);
    }
  }

  /// A player who changed the team (or lost the chat) sees the one of the
  /// new team from then on.
  void _syncTeamChat(_Connection connection) {
    final id = connection.playerId;
    if (id == null || connection.isSpectator || connection.isCoHost) return;
    final team = _engine.state.game.teamChatOf(id);
    if (team == connection.chatTeam) return;
    connection
      ..chatTeam = team
      ..send(TeamChatMessage(_engine.social.teamChat(team)));
  }

  void _sendCoHostState(QuizEngineState state) {
    CoHostSnapshotMessage? message;
    for (final connection in _connections.values.toList()) {
      if (!connection.isCoHost) continue;
      // Host data only over the authorised connection.
      message ??= CoHostSnapshotMessage(
        game: state.game.coHostView(),
        notice: state.notice,
      );
      connection.send(message);
    }
  }

  /// The game of the last state the engine published.
  GameState? _seenGame;

  void _broadcastState(QuizEngineState state) {
    _diagnostics?.gameChanged(state.game);
    _sendCoHostState(state);
    final seen = _seenGame;
    _seenGame = state.game;
    // A device measured its clock: nobody but the host sees that (#216).
    if (seen != null && seen.sameButClocks(state.game)) return;
    if (state.game.chatOnTv != _chatOnTv) {
      _chatOnTv = state.game.chatOnTv;
      final entries = _chatOnTv ? _engine.social.chat : const <ChatEntry>[];
      for (final connection in _connections.values.toList()) {
        if (connection.isSpectator) connection.send(ChatMessage(entries));
      }
    }
    _pendingPlayerIds.removeWhere(state.game.players.containsKey);
    final removed = _knownPlayerIds.difference(state.game.players.keys.toSet());
    _knownPlayerIds = state.game.players.keys.toSet();
    for (final connection in _connections.values.toList()) {
      final oldId = connection.playerId;
      final reboundId = _engine.identityTransfers[oldId];
      final token = _activeTokens[oldId];
      if (reboundId != null && token != null && removed.contains(oldId)) {
        connection.playerId = reboundId;
        _activeTokens[reboundId] = token;
        unawaited(_completeRebind(connection, reboundId, token));
      }
    }
    for (final id in removed) {
      _resumeTokens.remove(id);
      _activeTokens.remove(id);
    }
    // Revoke transport authority before persistence or another inbound frame.
    for (final connection in _connections.values.toList()) {
      if (connection.playerId != null &&
          removed.contains(connection.playerId)) {
        final banned = _engine.access.state.bannedPlayerIds.contains(
          connection.playerId,
        );
        connection.playerId = null;
        _reject(
          connection,
          banned ? 'banned' : 'kicked',
          banned
              ? 'This participant is banned for this session.'
              : 'You were removed. Joining again requires a new admission.',
          close: true,
        );
      }
    }
    _connections.values.toList().forEach(_syncTeamChat);
    if (_connections.isEmpty) return;
    if (_joinsUnderWay) {
      // A stampede of joins changes the roster with every join; the room
      // hears of it a few times per second instead (#152). Order and
      // fairness never depend on when a snapshot leaves.
      final wait =
          _broadcastReleasedAt + joinBroadcastHold.inMicroseconds - _now();
      if (wait > 0) {
        _broadcastHeld = true;
        _broadcastHold ??= Timer(
          Duration(microseconds: wait),
          _releaseBroadcast,
        );
        return;
      }
      _broadcastReleasedAt = _now();
    }
    _scheduleBroadcast();
  }

  /// The game of the last snapshot sent to the room.
  GameState? _lastBroadcastGame;

  Future<void> _broadcastCommitted(int revision) async {
    try {
      await _engine.persistRecovery?.call();
    } on Object {
      if (revision == _broadcastRevision) {
        for (final connection in _connections.values.toList()) {
          if (connection.playerId != null || connection.isSpectator) {
            _sendSnapshot(connection);
          }
          connection.send(
            const ProtocolErrorMessage(
              code: 'recoveryUnavailable',
              message: 'Recovery could not be saved. Check free space and storage permissions; the last successful save is retained. Retry before continuing.',
            ),
          );
        }
      }
      return;
    }
    if (_connections.isEmpty) return;
    final game = _engine.publishedGame;
    // A newer change is already on its way with its own save. This snapshot
    // is only skipped when it would repeat the last one: a room that changes
    // faster than the host saves (large rooms have large save files) would
    // otherwise hear nothing as long as it stays busy (#152).
    if (revision != _broadcastRevision && identical(game, _lastBroadcastGame)) {
      return;
    }
    _lastBroadcastGame = game;
    final redacted = guestSnapshotOf(game, title: serverName);
    final shared = _SharedSnapshot(
      redacted,
      _engine.mediaPreload.keysFor(game),
    );
    for (final connection in _connections.values.toList(growable: false)) {
      if (connection.playerId != null &&
          !game.players.containsKey(connection.playerId)) {
        // Joining right now: the engine has not taken the player in yet.
        // Nobody was removed; the snapshot follows with the acceptance.
        if (_pendingPlayerIds.contains(connection.playerId)) continue;
        connection.send(
          const ProtocolErrorMessage(
            code: 'kicked',
            message: 'Der Spielleiter hat dich aus der Sitzung entfernt.',
          ),
        );
        connection.playerId = null;
        _onDisconnected(connection, reason: 'removed');
        connection.closeSocket();
        continue;
      }
      if (connection.isLobby) {
        connection.send(_lobbySnapshot());
      } else if (connection.playerId != null || connection.isSpectator) {
        _sendSnapshot(connection, redacted: redacted, shared: shared);
      }
    }
    _syncGrants();
  }

  Future<void> _completeRebind(
    _Connection connection,
    String id,
    String token,
  ) async {
    connection.identityRetry?.cancel();
    try {
      await _engine.persistRecovery?.call();
      if (!_connections.containsKey(connection.id)) return;
      connection.send(
        JoinAcceptedMessage(
          playerId: id,
          hostTimeMicros: _now(),
          resumeToken: token,
          accessToken: _engine.access.issueReadCredential(connection.id),
          avatars: true,
        ),
      );
      _sendSnapshot(connection);
      _sendPreload(connection);
      _sendDeviceCheck(connection);
    } on Object {
      connection.send(
        const ProtocolErrorMessage(
          code: 'recoveryUnavailable',
          message: 'Identity reassignment could not be saved. Ask the host to retry before continuing.',
        ),
      );
      if (_connections.containsKey(connection.id)) {
        connection.identityRetry = Timer(const Duration(seconds: 2), () {
          if (_connections.containsKey(connection.id) &&
              connection.playerId == id) {
            unawaited(_completeRebind(connection, id, token));
          }
        });
      }
    }
  }

  GameSnapshotMessage _snapshotFor(
    _Connection connection, {
    GameState? redacted,
    _SharedSnapshot? shared,
  }) {
    final game = _engine.publishedGame;
    final id = connection.playerId;
    final guest = redacted ?? guestSnapshotOf(game, title: serverName);
    // The own team sees its stake, nobody else's (#81).
    final personal = game.personalizedFor(guest, id);
    if (connection.snapshotDeltas) {
      _syncRoster(guest.players);
      final common = shared ?? _SharedSnapshot(guest, const []);
      _syncGameFields(common.fields);
      final ({String encoded, GameDelta delta}) fields;
      if (identical(personal, guest)) {
        final base = connection.gameRevision;
        fields = common.deltas[base] ??= _gameDeltaFrom(base, common.fields);
        connection
          ..gameRevision = _gameRevision
          ..ownGame = null;
      } else {
        // A game of its own (memes, a poker team's stake): compared with what
        // this very device holds (#216). Back in the common game it gets
        // everything once.
        final held = connection.ownGame;
        final own = _ownGame(
          personal,
          common.fields,
          revision: (held?.revision ?? 0) + 1,
          parts: connection.partDeltas,
        );
        fields = own.since(held);
        connection
          ..gameRevision = null
          ..ownGame = own;
      }
      return GameSnapshotMessage(
        personal.copyWith(players: const {}),
        ownSubmissionAccepted: id == null ? null : game.round.hasSubmitted(id),
        answers: id == null ? null : _answersOf(game, id),
        mediaKeys: shared?.mediaKeys ?? _engine.mediaPreload.keysFor(game),
        encodedGame: fields.encoded,
        gameDelta: fields.delta,
        roster: _rosterDeltaFor(connection),
      );
    }
    return GameSnapshotMessage(
      personal,
      ownSubmissionAccepted: id == null ? null : game.round.hasSubmitted(id),
      answers: id == null ? null : _answersOf(game, id),
      // Only keys of media guests may see right now.
      mediaKeys: shared?.mediaKeys ?? _engine.mediaPreload.keysFor(game),
      // Most players see the very same game: encoded once per broadcast.
      encodedGame: identical(personal, guest) ? shared?.encodedGame : null,
    );
  }

  /// [personal] field by field; what is the same for all guests comes from
  /// [common].
  static _OwnGame _ownGame(
    GameState personal,
    Map<String, String> common, {
    required int revision,
    required bool parts,
  }) {
    final own = personal.personalFieldsToJson();
    final meme = switch (own['meme']) {
      final JsonMap value when parts => {
        for (final MapEntry(:key, value: field) in value.entries)
          key: jsonEncode(field),
      },
      _ => null,
    };
    return _OwnGame(
      revision: revision,
      meme: meme,
      fields: {
        ...common,
        for (final MapEntry(:key, :value) in own.entries)
          key: key == 'meme' && meme != null
              ? _joinFields(meme, meme.keys)
              : jsonEncode(value),
      },
    );
  }

  /// The guest game (without players) as clients with deltas know it
  /// (#152), field by field, with the fields of the last
  /// [_rosterLogLength] changes.
  Map<String, String> _gameFields = const {};
  int _gameRevision = 0;
  final List<({int revision, Set<String> keys})> _gameChanges = [];

  void _syncGameFields(Map<String, String> fields) {
    if (identical(fields, _gameFields)) return;
    final changed = {
      for (final entry in fields.entries)
        if (_gameFields[entry.key] != entry.value) entry.key,
      for (final key in _gameFields.keys)
        if (!fields.containsKey(key)) key,
    };
    _gameFields = fields;
    if (changed.isEmpty) return;
    _gameRevision++;
    _gameChanges.add((revision: _gameRevision, keys: changed));
    if (_gameChanges.length > _rosterLogLength) _gameChanges.removeAt(0);
  }

  /// The fields a client at [base] lacks, encoded.
  ({String encoded, GameDelta delta}) _gameDeltaFrom(
    int? base,
    Map<String, String> fields,
  ) {
    final covered =
        base != null &&
        base <= _gameRevision &&
        (base == _gameRevision ||
            (_gameChanges.isNotEmpty &&
                _gameChanges.first.revision <= base + 1));
    if (!covered) {
      return (
        encoded: _joinFields(fields, fields.keys),
        delta: GameDelta(revision: _gameRevision),
      );
    }
    final keys = {
      for (final change in _gameChanges)
        if (change.revision > base) ...change.keys,
    };
    return (
      encoded: _joinFields(fields, keys),
      delta: GameDelta(
        revision: _gameRevision,
        base: base,
        removed: [
          for (final key in keys)
            if (!fields.containsKey(key)) key,
        ],
      ),
    );
  }

  /// The roster as clients with roster deltas know it (#152): every change
  /// gets a revision, the last [_rosterLogLength] changes are kept so that a
  /// client a few revisions behind still gets a small delta.
  Map<String, Player> _roster = const {};
  int _rosterRevision = 0;
  final List<({int revision, Set<String> ids})> _rosterChanges = [];
  static const _rosterLogLength = 64;

  void _syncRoster(Map<String, Player> players) {
    if (identical(players, _roster)) return;
    final changed = {
      for (final entry in players.entries)
        if (_roster[entry.key] != entry.value) entry.key,
      for (final id in _roster.keys)
        if (!players.containsKey(id)) id,
    };
    _roster = players;
    if (changed.isEmpty) return;
    _rosterRevision++;
    _rosterChanges.add((revision: _rosterRevision, ids: changed));
    if (_rosterChanges.length > _rosterLogLength) _rosterChanges.removeAt(0);
  }

  /// What [connection] needs to reach the current roster; afterwards it holds
  /// it.
  RosterDelta _rosterDeltaFor(_Connection connection) {
    final base = connection.rosterRevision;
    connection.rosterRevision = _rosterRevision;
    if (base == _rosterRevision) {
      return RosterDelta(revision: _rosterRevision, base: base);
    }
    final covered =
        base != null &&
        base < _rosterRevision &&
        (_rosterChanges.isNotEmpty &&
            _rosterChanges.first.revision <= base + 1);
    if (!covered) {
      return RosterDelta(
        revision: _rosterRevision,
        upsert: _roster.values.toList(growable: false),
      );
    }
    final ids = {
      for (final change in _rosterChanges)
        if (change.revision > base) ...change.ids,
    };
    return RosterDelta(
      revision: _rosterRevision,
      base: base,
      upsert: [for (final id in ids) ?_roster[id]],
      remove: [
        for (final id in ids)
          if (!_roster.containsKey(id)) id,
      ],
    );
  }

  /// Offers the encrypted uploads of the quiz for preloading.
  void _sendPreload(_Connection connection, {bool evenEmpty = false}) {
    final manifest = _engine.mediaPreload.manifest;
    if (manifest.items.isEmpty && !evenEmpty) return;
    connection.send(MediaPreloadMessage(manifest));
  }

  /// The own and team answers of [playerId], with the live drafts as long as
  /// the published snapshot shows the round they belong to.
  PlayerAnswers _answersOf(GameState game, String playerId) {
    final answers = playerAnswersOf(game, playerId);
    final round = _engine.state.game.round;
    return game.round.question?.id == round.question?.id &&
            game.round.startedAtHostMicros == round.startedAtHostMicros
        ? answers.withDrafts(_engine.teamDraftsOf(playerId))
        : answers;
  }

  void _onDraftChanged(String playerId) {
    _changedDrafts.add(playerId);
    _draftTimer ??= Timer(draftInterval, () {
      _draftTimer = null;
      _sendTeamDrafts();
    });
  }

  /// Sends changed drafts to the connected members of the same team only.
  void _sendTeamDrafts() {
    final game = _engine.state.game;
    final round = game.round;
    final teams = {
      for (final id in _changedDrafts) ?game.sharedAnswerTeamOf(id),
    };
    _changedDrafts.clear();
    final questionId = round.question?.id;
    final startedAt = round.startedAtHostMicros;
    if (teams.isEmpty || questionId == null || startedAt == null) return;
    final published = _engine.publishedGame.round;
    // Guests only know the round they were shown.
    if (published.question?.id != questionId ||
        published.startedAtHostMicros != startedAt) {
      return;
    }
    for (final connection in _connections.values.toList(growable: false)) {
      final id = connection.playerId;
      if (id == null || connection.isSpectator) continue;
      if (!teams.contains(game.sharedAnswerTeamOf(id))) continue;
      connection.send(
        TeamDraftsMessage(
          questionId: questionId,
          roundStartedAt: startedAt,
          drafts: _engine.teamDraftsOf(id),
        ),
      );
    }
  }

  WelcomeMessage _welcome(_Connection connection) => WelcomeMessage(
    connectionId: connection.id,
    hostTimeMicros: _now(),
    serverName: serverName,
  );

  LobbySnapshotMessage _lobbySnapshot() => LobbySnapshotMessage(
    teams: _engine.publishedGame.teams,
    requiresTeam: _engine.publishedGame.poker != null,
    codeRequired: _engine.access.state.codeHash != null,
    locked: _engine.access.state.locked,
    requireApproval: _engine.access.state.requireApproval,
    allowTeamCreation:
        _engine.publishedGame.allowTeamCreation &&
        _engine.publishedGame.meme == null,
    solo: _engine.publishedGame.meme != null,
  );

  bool _checkCode(_Connection connection, String? code) {
    final hash = _engine.access.state.codeHash;
    if (hash == null) return true;
    if (_now() - _codeWindowStart >=
        const Duration(minutes: 1).inMicroseconds) {
      _codeWindowStart = _now();
      _failedCodes = 0;
    }
    // The session-wide budget survives new sockets, including relay sockets.
    if (_failedCodes >= 10 || connection.failedCodes >= 5) {
      _reject(
        connection,
        'codeRateLimited',
        'Too many code attempts. Wait one minute and reconnect.',
      );
      return false;
    }
    if (code == null || code.isEmpty) {
      _reject(
        connection,
        'codeRequired',
        'Enter the join code supplied by the host.',
      );
      return false;
    }
    if (code.length > 64 || SessionAccess.digestCredential(code) != hash) {
      _failedCodes++;
      connection.failedCodes++;
      _reject(
        connection,
        'invalidCode',
        'The join code is missing or incorrect.',
      );
      return false;
    }
    return true;
  }

  void _reject(
    _Connection connection,
    String code,
    String message, {
    bool close = false,
  }) {
    connection.send(ProtocolErrorMessage(code: code, message: message));
    if (close) {
      _onDisconnected(connection, reason: 'refused: $code');
      unawaited(connection.closeSocket());
    }
  }

  void _accessChanged(SessionAccessState policy) {
    for (final connection in _connections.values.toList()) {
      if (connection.isSpectator &&
          (!policy.allowSpectators ||
              connection.spectatorCodeHash != policy.codeHash)) {
        _reject(
          connection,
          'spectatorAccessChanged',
          'Spectator access changed. Enter the current code to reconnect.',
          close: true,
        );
        continue;
      }
      final pending = connection.pendingJoin;
      if (pending != null) {
        final decision = policy.requests[connection.id]?.decision;
        if (policy.locked || decision == AdmissionDecision.rejected) {
          connection.pendingJoin = null;
          _reject(
            connection,
            policy.locked ? 'lobbyLocked' : 'admissionRejected',
            policy.locked
                ? 'The lobby is locked. Existing players can still reconnect.'
                : 'The host declined your join request.',
            close: true,
          );
        } else if (decision == AdmissionDecision.approved) {
          connection.pendingJoin = null;
          _engine.access.forget(connection.id);
          unawaited(_onFrame(connection, pending.encode(), approved: true));
        }
      } else if (connection.isLobby) {
        connection.send(_lobbySnapshot());
      }
    }
    unawaited(_saveAccess());
  }

  void _guestWifiChanged(GuestWifi? wifi) {
    for (final connection in _connections.values.toList()) {
      if (connection.isSpectator) connection.send(GuestWifiMessage(wifi));
    }
  }

  Future<void> _saveAccess() async {
    try {
      await _engine.persistRecovery?.call();
    } on Object {
      _log(
        ServerLogLevel.error,
        'Session access settings could not be saved. Retry recovery storage.',
      );
    }
  }

  void _log(ServerLogLevel level, String message) => _onLog?.call(
    ServerLogEntry(level: level, message: message, atMicros: _now()),
  );
}
