/// Web socket hub of the embedded host.
///
/// Owns the open connections, translates inbound [ClientMessage]s into
/// [QuizEngineEvent]s and pushes every engine transition back to the clients as
/// a redacted [GameSnapshotMessage].
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:shelf/shelf.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../core/engine/guest_wifi_cubit.dart';
import '../../core/engine/meme_action_events.dart';
import '../../core/engine/quiz_engine_bloc.dart';
import '../../core/engine/session_access.dart';
import '../../core/data/game_protocol_builder.dart';
import '../../core/data/session_recovery.dart';
import '../../core/models/models.dart';
import '../../core/protocol/messages.dart';
import '../../core/sync/clock.dart';
import '../server_contract.dart';
import 'socket_upgrade.dart';

/// One open web socket, possibly not joined yet.
final class _Connection {
  _Connection({
    required this.id,
    required this.sendFrame,
    required this.closeSocket,
  });

  final String id;
  final void Function(String) sendFrame;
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

  /// A remote control of the host (#98), accepted with the host's token.
  bool isCoHost = false;

  /// Pictures of creative tasks arriving in pieces (#101).
  final Map<String, List<String?>> uploads = {};

  /// Whether this socket only watches (TV screen); it never owns a player.
  bool isSpectator = false;
  bool isLobby = false;
  JoinRequest? pendingJoin;
  int failedCodes = 0;
  String? spectatorCodeHash;

  void send(ServerMessage message) {
    try {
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
}

/// Bridges web socket traffic and the [QuizEngineBloc].
class SocketHub {
  /// Creates a hub for [engine].
  SocketHub({
    required QuizEngineBloc engine,
    required this.serverName,
    NowMicros now = systemNowMicros,
    void Function(ServerLogEntry entry)? onLog,
    GuestWifiCubit? guestWifi,
  }) : _engine = engine,
       _now = now,
       _onLog = onLog,
       _guestWifi = guestWifi {
    _listenToEngine();
    _guestWifiSubscription = guestWifi?.stream.listen(_guestWifiChanged);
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

  void _listenToEngine() {
    _knownPlayerIds = _engine.state.game.players.keys.toSet();
    _chatOnTv = _engine.state.game.chatOnTv;
    _engineSubscription = _engine.stream.listen(_broadcastState);
    _draftSubscription = _engine.draftChanges.listen(_onDraftChanged);
    _reactionSubscription = _engine.social.reactions.listen(_onReaction);
    _chatSubscription = _engine.social.chatChanges.listen(_sendChat);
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
    await _coHostSubscription?.cancel();
    await _accessSubscription?.cancel();
    _engineSubscription = null;
    _draftSubscription = null;
    _reactionSubscription = null;
    _chatSubscription = null;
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
      if (connection.isCoHost) continue;
      if (id == null && !connection.isSpectator) continue;
      connection.send(_snapshotFor(connection));
      // Players always get the chat, TVs only when the host shows it there.
      if (id != null || _chatOnTv) {
        connection.send(ChatMessage(next.social.chat));
      }
      _sendPreload(connection);
    }
    _sendCoHostState(next.state);
  }

  final NowMicros _now;
  final void Function(ServerLogEntry entry)? _onLog;

  /// Guest Wi-Fi shown on TV screens; only the LAN host passes one.
  final GuestWifiCubit? _guestWifi;
  StreamSubscription<GuestWifi?>? _guestWifiSubscription;
  final Map<String, _Connection> _connections = <String, _Connection>{};

  StreamSubscription<QuizEngineState>? _engineSubscription;
  StreamSubscription<String>? _draftSubscription;
  StreamSubscription<Reaction>? _reactionSubscription;
  StreamSubscription<List<ChatEntry>>? _chatSubscription;
  StreamSubscription<void>? _coHostSubscription;

  /// Reactions collected for the next message to the TVs (#106).
  final List<Reaction> _pendingReactions = [];
  Timer? _reactionTimer;
  static const reactionInterval = Duration(milliseconds: 300);

  /// Most sockets one room serves (players, TVs and co-hosts together): a
  /// guard against floods. The load test (#121, `docs/performance.md`)
  /// shows the host far from its limits below it.
  static const maxConnections = 128;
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
  void attach({
    required Stream<dynamic> stream,
    required void Function(String) send,
    required Future<void> Function() close,
  }) => _attach(stream, send, close);

  /// Closes every socket and stops listening to the engine.
  Future<void> close() async {
    _heartbeatTimer?.cancel();
    _broadcastTimer?.cancel();
    await _guestWifiSubscription?.cancel();
    await _stopListeningToEngine();
    _draftTimer?.cancel();
    _reactionTimer?.cancel();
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
    Future<void> Function() close,
  ) {
    if (_connections.length >= maxConnections) {
      // Said out loud: a guest otherwise only sees a dropped connection, the
      // host nothing at all (#121).
      _log(
        ServerLogLevel.warning,
        'Room full: refused a device beyond $maxConnections connections.',
      );
      try {
        send(
          const ProtocolErrorMessage(
            code: 'roomFull',
            message:
                'Der Raum ist voll (höchstens 128 Geräte inklusive TVs). Frag die Spielleitung, ob ein Gerät den Raum verlassen kann.',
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
    );
    connection.lastFrameAt = _now();
    _connections[connection.id] = connection;
    _log(ServerLogLevel.info, 'Socket ${connection.id} connected.');

    connection.send(
      WelcomeMessage(
        connectionId: connection.id,
        hostTimeMicros: _now(),
        serverName: serverName,
      ),
    );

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
          connection.send(const AdmissionPendingMessage());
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
                game.players.length + _pendingPlayerIds.length >= 256) ||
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
            !game.allowTeamCreation &&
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
          connection.send(const AdmissionPendingMessage());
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
          _onDisconnected(connection, reason: 'replaced');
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
          ),
        );
        connection.send(_snapshotFor(connection));
        _sendPreload(connection);
        _sendDeviceCheck(connection);
        if (_engine.social.chat.isNotEmpty) {
          connection.send(ChatMessage(_engine.social.chat));
        }
        _log(ServerLogLevel.info, 'Participant $playerId joined.');

      case LobbyRequest():
        if (connection.playerId != null || connection.isSpectator) return;
        if (connection.pendingJoin != null) {
          connection.send(const AdmissionPendingMessage());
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
            accessToken: _engine.access.issueReadCredential(connection.id),
          ),
        );
        connection.send(_snapshotFor(connection));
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

      case SyncPing(:final clientSentAtMicros):
        // Stamped last so that parsing cost is not attributed to the network.
        connection.send(
          SyncPong(
            clientSentAtMicros: clientSentAtMicros,
            hostTimeMicros: _now(),
          ),
        );

      case ClockReport(:final clockOffsetMicros, :final roundTripMicros):
        if (roundTripMicros < 0 || roundTripMicros > 30000000) return;
        final playerId = connection.playerId;
        if (playerId == null) return;
        _engine.add(
          TimeSyncEvent(
            playerId: playerId,
            clockOffsetMicros: clockOffsetMicros,
            roundTripMicros: roundTripMicros,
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
            (startedAt != null && trusted.hostTimestampMicros < startedAt)) {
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
        _onDisconnected(connection, reason: 'kicked');
        connection.closeSocket();
    }
  }

  void _onDisconnected(_Connection connection, {String? reason}) {
    if (_connections.remove(connection.id) == null) return;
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

  void _broadcastState(QuizEngineState state) {
    _sendCoHostState(state);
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
    if (_connections.isEmpty) return;
    _scheduleBroadcast();
  }

  Future<void> _broadcastCommitted(int revision) async {
    try {
      await _engine.persistRecovery?.call();
    } on Object {
      if (revision == _broadcastRevision) {
        for (final connection in _connections.values.toList()) {
          if (connection.playerId != null || connection.isSpectator) {
            connection.send(_snapshotFor(connection));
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
    if (revision != _broadcastRevision || _connections.isEmpty) return;
    final game = _engine.publishedGame;
    final redacted = guestSnapshotOf(game, title: serverName);
    final shared = _SharedSnapshot(
      redacted,
      _engine.mediaPreload.keysFor(game),
    );
    for (final connection in _connections.values.toList(growable: false)) {
      if (connection.playerId != null &&
          !game.players.containsKey(connection.playerId)) {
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
        connection.send(
          _snapshotFor(connection, redacted: redacted, shared: shared),
        );
      }
    }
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
        ),
      );
      connection.send(_snapshotFor(connection));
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

  /// Offers the encrypted uploads of the quiz for preloading.
  void _sendPreload(_Connection connection) {
    final manifest = _engine.mediaPreload.manifest;
    if (manifest.items.isEmpty) return;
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

  LobbySnapshotMessage _lobbySnapshot() => LobbySnapshotMessage(
    teams: _engine.publishedGame.teams,
    requiresTeam: _engine.publishedGame.poker != null,
    codeRequired: _engine.access.state.codeHash != null,
    locked: _engine.access.state.locked,
    requireApproval: _engine.access.state.requireApproval,
    allowTeamCreation: _engine.publishedGame.allowTeamCreation,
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
      _onDisconnected(connection, reason: 'refused');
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
