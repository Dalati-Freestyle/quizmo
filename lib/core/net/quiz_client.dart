/// The pure Dart player client.
///
/// Runs unchanged on Flutter Web, Android, iOS and desktop: it only depends on
/// `package:http` and `package:web_socket_channel`, never on `dart:io`.
///
/// ## Connection sequence
///
/// 1. `POST /api/sync-time` a handful of times to measure the clock offset.
/// 2. Upgrade to `ws://host:port/ws`.
/// 3. Send a [JoinRequest] carrying the measured offset.
/// 4. Keep re-probing the clock over the socket so drift cannot accumulate.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

import '../diagnostics/diagnostic_log.dart';
import '../models/models.dart';
import '../protocol/messages.dart';
import '../engine/co_host.dart';
import '../engine/social_feed.dart';
import '../sync/clock.dart';
import '../sync/clock_sync.dart';
import 'block_grants.dart';
import 'close_socket.dart';
import 'origin_socket.dart';
import 'room_keys.dart';
import 'sealed_channel.dart';
import 'relay_access.dart';
import 'retry_backoff.dart';
import 'session_uri.dart';

/// Lifecycle of a [QuizClient].
enum QuizClientStatus {
  /// No socket is open.
  disconnected,

  /// The clock handshake or the socket upgrade is in progress.
  connecting,

  /// The socket is open and the join request was accepted.
  connected,

  reconnecting,

  closed,

  /// The connection failed; see `QuizClient.lastError`.
  failed,
}

final class JoinRejectedException extends StateError {
  JoinRejectedException(this.code, String message) : super(message);
  final String code;
  @override
  String toString() => message;
}

/// A connection attempt somebody ended on purpose (a new attempt, a
/// disconnect, a disposed client); never retried.
final class _Cancelled extends StateError {
  _Cancelled() : super('The connection attempt was cancelled.');
}

/// An attempt of `QuizClient.connect` failed in a way a later one may not.
final class _RetryJoin implements Exception {
  _RetryJoin(this.cause, this.stackTrace);
  final Object cause;
  final StackTrace stackTrace;
}

/// Talks to an embedded quiz host.
class QuizClient {
  /// Creates a client for the host reachable at [baseUri].
  QuizClient({
    required this.baseUri,
    http.Client? httpClient,
    NowMicros now = steadyNowMicros,
    NowMicros? wallClock,
    this.resyncInterval = const Duration(seconds: 10),
    RetryBackoff? backoff,
    DiagnosticLog? log,
  }) : _backoff = backoff ?? RetryBackoff(),
       log = log ?? DiagnosticLog.device,
       _http = httpClient ?? http.Client(),
       _ownsHttpClient = httpClient == null,
       _now = now,
       _wallClock =
           wallClock ??
           (identical(now, steadyNowMicros) ? systemNowMicros : null),
       clock = ClockSyncEstimator(now: now);

  /// Base address of the host, for example `http://192.168.1.42:8080`.
  final Uri baseUri;

  /// How often a series of clock probes is sent over the open socket.
  final Duration resyncInterval;

  /// Live clock offset estimate against the host.
  final ClockSyncEstimator clock;

  /// The technical log of this device (#227).
  final DiagnosticLog log;

  final http.Client _http;
  final bool _ownsHttpClient;
  final NowMicros _now;

  /// The clock of the device, only to notice that [_now] stood still.
  final NowMicros? _wallClock;
  int? _wallLead;

  /// Since when the clock estimate is out of date, `null` while it is good.
  int? _staleSince;

  /// What waits for a fresh clock estimate.
  final List<void Function()> _held = [];
  Timer? _staleTimer;

  /// Probes that follow the one under way, and the pause before the next.
  int _probesLeft = 0;
  Timer? _probeTimer;

  /// Probes of one series: the first wakes the radio of a phone that saves
  /// power, the others then travel without that delay (#232).
  static const probesPerSeries = 5;
  static const _probeGap = Duration(milliseconds: 40);

  /// The held buzzer this device reports ready for, and after the next series.
  int? _releaseRun;
  bool _readyPending = false;

  /// A held buzzer (#231): measures the clock right before it opens and tells
  /// the host that this device is ready.
  void _prepareBuzzer(GameState game) {
    final release = game.round.release;
    if (_playerId == null ||
        release == null ||
        !release.isWaiting ||
        release.run == _releaseRun) {
      return;
    }
    _releaseRun = release.run;
    _readyPending = true;
    _startSeries();
  }

  final _clockChanges = StreamController<void>.broadcast(sync: true);

  /// Fires after every completed probe of the clock.
  Stream<void> get clockChanges => _clockChanges.stream;

  final StreamController<GameState> _games =
      StreamController<GameState>.broadcast();
  final _snapshots = StreamController<GameSnapshotMessage>.broadcast();
  Stream<GameSnapshotMessage> get snapshots => _snapshots.stream;
  final StreamController<QuizClientStatus> _statuses =
      StreamController<QuizClientStatus>.broadcast();
  final StreamController<ProtocolErrorMessage> _errors =
      StreamController<ProtocolErrorMessage>.broadcast();
  final StreamController<LobbySnapshotMessage> _lobbies =
      StreamController<LobbySnapshotMessage>.broadcast();
  final StreamController<TeamDraftsMessage> _teamDrafts =
      StreamController<TeamDraftsMessage>.broadcast();
  bool _inLobby = false;
  bool _awaitingLobby = false;
  bool _awaitingApproval = false;
  final _admissions = StreamController<bool>.broadcast();
  Stream<bool> get admissions => _admissions.stream;
  final _guestWifi = StreamController<GuestWifi?>.broadcast();

  /// Guest Wi-Fi announcements of a LAN host (spectators only).
  Stream<GuestWifi?> get guestWifi => _guestWifi.stream;

  final _deviceChecks = StreamController<String?>.broadcast();
  final _preloads = StreamController<MediaPreloadManifest>.broadcast();

  /// The encrypted media the host offers for preloading.
  Stream<MediaPreloadManifest> get preloads => _preloads.stream;

  /// Device checks of the host's technical check: an id asks the player to
  /// confirm the device by a tap, `null` ends the request.
  Stream<String?> get deviceChecks => _deviceChecks.stream;

  final _collected = StreamController<bool>.broadcast();
  bool _collectsLog = false;

  /// Whether the host collects the technical log of this device (#227).
  Stream<bool> get logCollected => _collected.stream;

  void _onDiagnostics(DiagnosticsMessage message) {
    _collectsLog = message.collect;
    if (!_collected.isClosed) _collected.add(message.collect);
    final after = message.after;
    if (!_collectsLog || after == null) return;
    final piece = log.sessionEntries(
      after: after,
      maxChars: DiagnosticsChunkMessage.maxChars,
    );
    try {
      _send(
        DiagnosticsChunkMessage(
          logId: log.id,
          entries: piece.entries,
          more: piece.more,
          app: log.app,
          platform: log.platform,
          dropped: log.dropped,
        ),
      );
    } on StateError {
      // The socket closed meanwhile; the host asks again after a reconnect.
    }
  }

  String? _loggedPhase;

  void _logPhase(GameState game) {
    final phase = describePhase(game);
    if (phase == _loggedPhase) return;
    _loggedPhase = phase;
    log.add(DiagnosticKind.phase, phase);
  }

  int _loggedOffset = 0;
  int _loggedTrip = 0;
  int? _clockLoggedAt;

  /// Writes a measured clock: the first one, every notable change and one
  /// every five minutes.
  void _logClock() {
    log.clockOffsetMicros = clock.clockOffsetMicros;
    final last = _clockLoggedAt;
    final offset = clock.clockOffsetMicros;
    final trip = clock.roundTripMicros;
    final now = _now();
    if (last != null &&
        (offset - _loggedOffset).abs() < 5000 &&
        (trip < 50000 || trip < _loggedTrip * 2) &&
        now - last < const Duration(minutes: 5).inMicroseconds) {
      return;
    }
    _clockLoggedAt = now;
    _loggedOffset = offset;
    _loggedTrip = trip;
    final unsure = clock.jitterMicros > ClockSyncEstimator.unsureAboveMicros;
    log.add(
      DiagnosticKind.clock,
      'Offset ${formatSignedMicrosAsMillis(offset)}, round trip '
      '${formatMicrosAsMillis(trip)}, jitter '
      '${formatMicrosAsMillis(clock.jitterMicros)}',
      level: unsure ? DiagnosticLevel.warning : DiagnosticLevel.info,
    );
  }

  /// Takes the grants for encrypted media on the server (#228); whoever
  /// reconnects with a new client passes its own on.
  BlockGrants grants = BlockGrants();

  WebSocketChannel? _channel;

  /// Encrypts the connection to an internet room with a key (#228).
  SealedGuestEnd? _sealed;
  StreamSubscription<dynamic>? _socketSubscription;
  Timer? _resyncTimer;
  Completer<void>? _joinCompleter;
  String? _playerId;
  String? _resumeToken;
  String? _accessToken;
  bool _hostServesMemes = false;

  /// The credential a TV loads meme pictures from the LAN host with (#192);
  /// `null` when the host serves none.
  String? get tvMemeCredential => _hostServesMemes ? _accessToken : null;
  Uri get mediaBaseUri => _accessToken == null
      ? baseUri
      : baseUri.replace(
          queryParameters: {
            ...baseUri.queryParameters,
            'access': _accessToken!,
          },
        );
  int _lastFrameAt = 0;
  String? _serverName;
  QuizClientStatus _status = QuizClientStatus.disconnected;
  Object? _lastError;
  bool _disposed = false;
  int _connectionGeneration = 0;
  Completer<void>? _syncProbe;

  /// Redacted session snapshots pushed by the host.
  Stream<GameState> get games => _games.stream;

  /// Connection lifecycle updates.
  Stream<QuizClientStatus> get statuses => _statuses.stream;

  /// Protocol level rejections that did not close the socket.
  Stream<ProtocolErrorMessage> get errors => _errors.stream;
  Stream<LobbySnapshotMessage> get lobbies => _lobbies.stream;

  /// Live input of the own team.
  Stream<TeamDraftsMessage> get teamDrafts => _teamDrafts.stream;

  final _reactions = StreamController<List<Reaction>>.broadcast();
  final _chat = StreamController<List<ChatEntry>>.broadcast();
  final _teamChat = StreamController<List<ChatEntry>>.broadcast();
  final _socialRefusals = StreamController<String>.broadcast();

  /// Anonymous reactions for the TV (#106).
  Stream<List<Reaction>> get reactions => _reactions.stream;

  /// The chat whenever it changes (#112).
  Stream<List<ChatEntry>> get chat => _chat.stream;

  /// The chat of the own team whenever it changes (#189).
  Stream<List<ChatEntry>> get teamChat => _teamChat.stream;

  /// Codes of refused reactions and chat messages (`SocialRefusal` names).
  Stream<String> get socialRefusals => _socialRefusals.stream;

  final _coHostSnapshots = StreamController<CoHostSnapshotMessage>.broadcast();
  CoHostRights? _coHostRights;

  /// Host view of the game for an accepted co-host (#98).
  Stream<CoHostSnapshotMessage> get coHostSnapshots => _coHostSnapshots.stream;

  /// Rights of this device as a co-host, `null` before it is accepted.
  CoHostRights? get coHostRights => _coHostRights;

  /// Connects as a remote control of the host with [token] (#98).
  Future<void> coHost({
    required String token,
    Duration joinTimeout = const Duration(seconds: 10),
  }) async {
    await disconnect();
    _emitStatus(QuizClientStatus.connecting);
    _lastError = null;
    try {
      await _openSocket();
      final accepted = Completer<void>();
      _joinCompleter = accepted;
      _send(CoHostRequest(token, diagnosticLog: log.id));
      await accepted.future.timeout(joinTimeout);
      _resyncTimer = Timer.periodic(resyncInterval, (_) => _probeOverSocket());
    } on Object catch (error) {
      _lastError = error;
      await disconnect();
      _emitStatus(QuizClientStatus.failed);
      rethrow;
    }
  }

  /// Sends a remote control command (only for an accepted co-host).
  void sendCoHost(CoHostCommand command) {
    if (_coHostRights == null) return;
    _send(CoHostCommandMessage(command));
  }

  final Map<String, Completer<String?>> _uploads = {};
  var _uploadCount = 0;

  /// Sends a picture of a creative task in pieces (#101) and returns its id
  /// on the host, or `null` when the host refused it.
  Future<String?> uploadPicture(Uint8List bytes, String mimeType) async {
    if (_playerId == null) return null;
    final id = 'u${DateTime.now().microsecondsSinceEpoch}-${_uploadCount++}';
    final data = base64Encode(bytes);
    final count = (data.length / UploadChunkMessage.chunkChars).ceil();
    if (count > UploadChunkMessage.maxChunks || count == 0) return null;
    final done = Completer<String?>();
    _uploads[id] = done;
    for (var index = 0; index < count; index++) {
      final start = index * UploadChunkMessage.chunkChars;
      final end = start + UploadChunkMessage.chunkChars;
      _send(
        UploadChunkMessage(
          uploadId: id,
          index: index,
          count: count,
          mimeType: mimeType,
          data: data.substring(start, end < data.length ? end : data.length),
        ),
      );
      // Paced, so the frame limit of the host is never reached.
      await Future<void>.delayed(const Duration(milliseconds: 60));
    }
    try {
      return await done.future.timeout(const Duration(seconds: 30));
    } on TimeoutException {
      return null;
    } finally {
      _uploads.remove(id);
    }
  }

  /// The own picture of this device (#167), a small JPEG; asked whenever it
  /// may be sent.
  Uint8List? Function()? avatar;
  bool _hostTakesAvatars = false;
  Uint8List? _sentAvatar;

  /// Sends the own picture when the host takes it and does not have it yet;
  /// call it after the picture changed.
  void offerAvatar() {
    if (!_hostTakesAvatars) return;
    final picture = avatar?.call();
    if (identical(picture, _sentAvatar)) return;
    _sentAvatar = picture;
    _send(AvatarMessage(picture == null ? null : base64Encode(picture)));
  }

  /// Votes for a gallery entry of a creative task (#101).
  void vote(String entryId) {
    if (_playerId == null) return;
    _send(VoteMessage(entryId));
  }

  /// A press in the reaction game of the lobby (#174), timed right here;
  /// [ageMicros] as in [pressBuzzer].
  void pressWarmup({int ageMicros = 0}) {
    if (_playerId == null) return;
    final at = _now() - ageMicros;
    _whenSynced(
      () => _send(
        WarmupPressMessage(
          clientTimestampMicros: at,
          clockOffsetMicros: clock.clockOffsetMicros,
        ),
      ),
    );
  }

  /// Presses in a duel (#234) for the signal at [signalAtMicros];
  /// [ageMicros] as in [pressBuzzer].
  void pressDuel(int signalAtMicros, {int ageMicros = 0}) {
    if (_playerId == null) return;
    final at = _now() - ageMicros;
    _whenSynced(
      () => _send(
        DuelPressMessage(
          signalAtMicros: signalAtMicros,
          clientTimestampMicros: at,
          clockOffsetMicros: clock.clockOffsetMicros,
        ),
      ),
    );
  }

  /// Rates a played question after the quiz (#173).
  void rateQuestion(String questionId, {required bool? up}) {
    if (_playerId == null) return;
    _send(RateQuestionMessage(questionId: questionId, up: up));
  }

  /// Sends a Meme-Party action (#116).
  void sendMeme(MemeAction action) {
    if (_playerId == null) return;
    _send(MemeMessage(action));
  }

  /// Sends a live reaction.
  void react(Reaction reaction) {
    if (_playerId == null) return;
    _send(ReactionMessage(reaction));
  }

  /// Writes in the chat.
  void postChat(String text) {
    if (_playerId == null) return;
    _send(ChatPostMessage(text));
  }

  /// Writes to the own team only (#189).
  void postTeamChat(String text) {
    if (_playerId == null) return;
    _send(TeamChatPostMessage(text));
  }

  /// Current lifecycle position.
  QuizClientStatus get status => _status;

  /// Server assigned player id, available once the join was accepted.
  String? get playerId => _playerId;
  String? get resumeToken => _resumeToken;

  /// Friendly name reported by the host.
  String? get serverName => _serverName;

  /// Why the last connection attempt failed.
  Object? get lastError => _lastError;

  /// The current instant, projected onto the host timeline.
  int get hostNowMicros => clock.hostNowMicros;

  /// Performs the handshake and joins the session as [name].
  ///
  /// Completes once the host confirmed the join, so [playerId] is guaranteed to
  /// be available afterwards.
  ///
  /// [handshakeProbes] controls how many HTTP round trips are used to seed the
  /// clock estimate; more probes mean a better chance of catching one that was
  /// not delayed by queueing.
  Future<void> connect({
    required String name,
    String? teamId,
    String? newTeamName,
    String? resumePlayerId,
    String? resumeToken,
    String? joinCode,
    int handshakeProbes = 5,
    Duration joinTimeout = const Duration(seconds: 10),
    int joinAttempts = defaultJoinAttempts,
  }) async {
    if (_disposed) throw StateError('This client has been disposed.');
    // A host that is busy letting many devices in (#152) answers late or
    // not at all: try again after a growing, random pause instead of
    // giving up. A refusal by the host is final.
    for (var attempt = 1; ; attempt++) {
      _joinAttempts = attempt;
      try {
        await _connectOnce(
          name: name,
          teamId: teamId,
          newTeamName: newTeamName,
          resumePlayerId: resumePlayerId,
          resumeToken: resumeToken,
          joinCode: joinCode,
          handshakeProbes: handshakeProbes,
          joinTimeout: joinTimeout,
          firstAttempt: attempt == 1,
          finalAttempt: attempt >= joinAttempts,
        );
        return;
      } on _RetryJoin catch (retry) {
        final generation = _connectionGeneration;
        await Future<void>.delayed(_backoff.delayFor(attempt));
        if (_disposed || generation != _connectionGeneration) {
          // Somebody disconnected or connected anew during the pause.
          Error.throwWithStackTrace(retry.cause, retry.stackTrace);
        }
      }
    }
  }

  /// How often [connect] tries by default before it reports the failure.
  static const defaultJoinAttempts = 3;

  final RetryBackoff _backoff;
  int _joinAttempts = 0;
  JoinRejectedException? _earlyRejection;

  /// Attempts the last [connect] needed (1 = the first one succeeded).
  int get joinAttempts => _joinAttempts;

  final _joinQueue = StreamController<JoinQueuedMessage?>.broadcast();
  int _queuedAt = -1 << 62;

  /// The place in the host's line while a join waits behind others (#152);
  /// `null` when the wait is over.
  Stream<JoinQueuedMessage?> get joinQueue => _joinQueue.stream;

  /// Waits for the answer to a join request. The limit only counts silence:
  /// a host that keeps reporting the place in its line is alive.
  Future<void> _awaitJoin(Completer<void> joined, Duration joinTimeout) async {
    while (true) {
      try {
        await joined.future.timeout(joinTimeout);
        return;
      } on TimeoutException {
        if (_awaitingApproval) return joined.future;
        if (_now() - _queuedAt < joinTimeout.inMicroseconds) continue;
        throw TimeoutException('The host did not answer the join request.');
      }
    }
  }

  /// Whether another attempt can help: everything but an answer of the host
  /// (a refusal stays a refusal) and a cancelled attempt.
  static bool _isTransient(Object error) =>
      error is! JoinRejectedException && error is! _Cancelled;

  Future<void> _connectOnce({
    required String name,
    required String? teamId,
    required String? newTeamName,
    required String? resumePlayerId,
    required String? resumeToken,
    required String? joinCode,
    required int handshakeProbes,
    required Duration joinTimeout,
    required bool firstAttempt,
    required bool finalAttempt,
  }) async {
    final joiningFromLobby = _inLobby && _channel != null;
    if (!joiningFromLobby) await _drop(announce: firstAttempt);
    final generation = _connectionGeneration;
    _emitStatus(QuizClientStatus.connecting);
    _lastError = null;
    _earlyRejection = null;
    clock.reset();

    try {
      if (isInternetSession(baseUri)) {
        if (!joiningFromLobby) await _openSocket();
        for (var i = 0; i < handshakeProbes; i++) {
          final probe = Completer<void>();
          _syncProbe = probe;
          _send(SyncPing(clientSentAtMicros: _now()));
          await probe.future.timeout(const Duration(seconds: 5));
          _checkAttempt(generation);
          await Future<void>.delayed(const Duration(milliseconds: 40));
        }
      } else {
        await _handshake(probes: handshakeProbes);
        _checkAttempt(generation);
        if (!joiningFromLobby) await _openSocket();
      }
      _checkAttempt(generation);
      if (_earlyRejection case final rejection?) throw rejection;
      final joined = Completer<void>();
      _joinCompleter = joined;

      _send(
        JoinRequest(
          name: name,
          teamId: teamId,
          newTeamName: newTeamName,
          resumePlayerId: resumePlayerId,
          resumeToken: resumeToken,
          joinCode: joinCode,
          clockOffsetMicros: clock.clockOffsetMicros,
          roundTripMicros: clock.roundTripMicros,
          snapshotDeltas: true,
          partDeltas: true,
          reportsReady: true,
          diagnosticLog: log.id,
        ),
      );

      await _awaitJoin(joined, joinTimeout);
      _checkAttempt(generation);
      _resyncTimer = Timer.periodic(resyncInterval, (_) => _probeOverSocket());
    } on Object catch (caught, stackTrace) {
      if (generation != _connectionGeneration || _disposed) rethrow;
      // What the host said counts, not how the attempt broke afterwards
      // (a closed socket, a probe without an answer).
      final Object error = caught is JoinRejectedException
          ? caught
          : _earlyRejection ?? caught;
      _lastError = error;
      if (!finalAttempt && !_inLobby && _isTransient(error)) {
        // Stays "connecting": the device is still on its way in.
        log.add(
          DiagnosticKind.connection,
          'Attempt $_joinAttempts failed: ${describeError(error)}',
          level: DiagnosticLevel.warning,
        );
        await _drop(announce: false);
        throw _RetryJoin(error, stackTrace);
      }
      if (!_inLobby) await disconnect();
      _emitStatus(
        error is JoinRejectedException && error.code == 'hostClosed'
            ? QuizClientStatus.closed
            : _inLobby && _channel != null
            ? QuizClientStatus.connected
            : QuizClientStatus.failed,
      );
      if (identical(error, caught)) rethrow;
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  Future<void> browseLobby({
    Duration timeout = const Duration(seconds: 10),
  }) async {
    await disconnect();
    _emitStatus(QuizClientStatus.connecting);
    _lastError = null;
    try {
      await _openSocket();
      final accepted = Completer<void>();
      _joinCompleter = accepted;
      _inLobby = true;
      _awaitingLobby = true;
      _send(const LobbyRequest());
      await accepted.future.timeout(timeout);
    } on Object catch (error) {
      _lastError = error;
      await disconnect();
      _emitStatus(
        error is JoinRejectedException && error.code == 'hostClosed'
            ? QuizClientStatus.closed
            : QuizClientStatus.failed,
      );
      rethrow;
    }
  }

  void renameTeam(String name) {
    if (_playerId == null) return;
    _send(RenameTeamMessage(name: name));
  }

  /// Confirms the device check [checkId] (a tap on the player device).
  ///
  /// Players confirm with a tap, a TV confirms that it shows the request.
  void confirmDeviceCheck(String checkId) {
    if (_status != QuizClientStatus.connected) return;
    try {
      _send(DeviceCheckReply(checkId));
    } on StateError {
      // The socket closed meanwhile; the host keeps waiting for this device.
    }
  }

  /// Watches the session as a read-only spectator, for example on a TV.
  ///
  /// Unlike [connect] this skips the clock handshake and never creates a
  /// player: the host only streams redacted snapshots to this client, and
  /// [pressBuzzer] / [submitChoice] stay no-ops because [playerId] is `null`.
  Future<void> watch({
    String? joinCode,
    Duration joinTimeout = const Duration(seconds: 10),
  }) async {
    await disconnect();
    _emitStatus(QuizClientStatus.connecting);
    _lastError = null;

    try {
      await _openSocket();

      final accepted = Completer<void>();
      _joinCompleter = accepted;

      _send(
        WatchRequest(
          joinCode: joinCode,
          snapshotDeltas: true,
          diagnosticLog: log.id,
        ),
      );
      await accepted.future.timeout(joinTimeout);
      _startSeries();
      _resyncTimer = Timer.periodic(resyncInterval, (_) => _probeOverSocket());
    } on Object catch (error) {
      _lastError = error;
      await disconnect();
      _emitStatus(
        error is JoinRejectedException && error.code == 'hostClosed'
            ? QuizClientStatus.closed
            : QuizClientStatus.failed,
      );
      rethrow;
    }
  }

  /// Sends a buzzer press for [questionId].
  ///
  /// The press is stamped with the *local* clock; the host timeline value is
  /// derived from `clientTimestamp - clockOffset` (architecture Rule 3).
  /// [ageMicros] is how long ago the touch happened, when it came late.
  void pressBuzzer(String questionId, {int ageMicros = 0}) {
    final id = _playerId;
    if (id == null) return;
    final at = _now() - ageMicros;
    _whenSynced(
      () => _send(
        SubmissionMessage(
          BuzzerPress(
            playerId: id,
            questionId: questionId,
            clientTimestampMicros: at,
            clockOffsetMicros: clock.clockOffsetMicros,
          ),
        ),
      ),
    );
  }

  /// Sends the choice [optionId] for [questionId].
  void submitChoice({required String questionId, required String optionId}) {
    submitAnswer(
      (id, timestamp, offset) => MultipleChoiceAnswer(
        playerId: id,
        questionId: questionId,
        clientTimestampMicros: timestamp,
        clockOffsetMicros: offset,
        optionId: optionId,
      ),
    );
  }

  void selectJeopardyCell(String questionId) =>
      _send(JeopardyPickMessage(questionId));
  void placeDailyDoubleWager(String questionId, int wager) =>
      _send(DailyDoubleWagerMessage(questionId: questionId, wager: wager));

  void useJoker({
    required int roundStartedAt,
    required String jokerId,
    String? targetTeamId,
  }) {
    if (_playerId == null) return;
    _send(
      UseJokerMessage(
        roundStartedAt: roundStartedAt,
        jokerId: jokerId,
        targetTeamId: targetTeamId,
      ),
    );
  }

  void placePokerWager({
    required int wager,
    String? questionId,
    int? roundStartedAt,
  }) {
    if (_playerId == null) return;
    _send(
      PokerWagerMessage(
        questionId: questionId,
        roundStartedAt: roundStartedAt,
        wager: wager,
      ),
    );
  }

  void submitAnswer(
    AnswerSubmission Function(String playerId, int timestamp, int offset) build,
  ) {
    final id = _playerId;
    if (id == null) return;
    final at = _now();
    _whenSynced(
      () => _send(SubmissionMessage(build(id, at, clock.clockOffsetMicros))),
    );
  }

  /// Tells the host how far this device got with preloading.
  void reportPreload(MediaPreloadStatus status) {
    try {
      _send(MediaPreloadReport(status));
    } on StateError {
      // Not connected; the next report after reconnecting counts.
    }
  }

  /// Tells the host that this TV cannot start media by itself (any more).
  void reportMediaBlocked(bool blocked) {
    try {
      _send(MediaBlockedReport(blocked));
    } on StateError {
      // Not connected; the host forgets a disconnected TV anyway.
    }
  }

  /// Reports input that is not sent yet; [content] builds it, `null` clears.
  void sendDraft({
    required String questionId,
    required int roundStartedAt,
    required int changedAtMicros,
    AnswerSubmission? content,
  }) {
    final id = _playerId;
    if (id == null) return;
    _whenSynced(
      () => _send(
        DraftMessage(
          AnswerDraft(
            playerId: id,
            questionId: questionId,
            roundStartedAt: roundStartedAt,
            clientTimestampMicros: changedAtMicros,
            clockOffsetMicros: clock.clockOffsetMicros,
            content: content,
          ),
        ),
      ),
    );
  }

  /// Closes the socket and stops the re-sync timer.
  Future<void> disconnect() => _drop(announce: true);

  /// Closes the socket; between two attempts of one [connect] the status
  /// stays as it is ([announce] false), so nobody takes the pause for the
  /// end of the session.
  Future<void> _drop({required bool announce}) async {
    final generation = ++_connectionGeneration;
    _resyncTimer?.cancel();
    _resyncTimer = null;
    _clockIsFresh();
    _stopSeries();
    _held.clear();
    _failJoin(StateError('The connection was closed while joining.'));

    final channel = _channel;
    final subscription = _socketSubscription;
    final sealed = _sealed;
    if (channel != null) {
      try {
        _send(const LeaveNotice());
      } on Object {
        // The socket is already gone; nothing left to clean up remotely.
      }
    }
    // Given up before the socket closes: its end is no lost connection
    // (#257), and a connection opened meanwhile stays untouched.
    _channel = null;
    _socketSubscription = null;
    _sealed = null;
    _playerId = null;
    _accessToken = null;
    _inLobby = false;
    _awaitingLobby = false;
    _awaitingApproval = false;
    if (!_admissions.isClosed) _admissions.add(false);
    _leaveQueue();
    if (channel != null) {
      await sealed?.flush();
      await closeSocket(channel);
    }
    await subscription?.cancel();
    await sealed?.cancel();
    if (announce &&
        generation == _connectionGeneration &&
        _status != QuizClientStatus.disconnected) {
      _emitStatus(QuizClientStatus.disconnected);
    }
  }

  void _leaveQueue() {
    _queuedAt = -1 << 62;
    if (!_joinQueue.isClosed) _joinQueue.add(null);
  }

  /// Releases every resource owned by this client.
  Future<void> dispose() async {
    _disposed = true;
    await disconnect();
    if (_ownsHttpClient) _http.close();
    await _games.close();
    await _snapshots.close();
    await _statuses.close();
    await _errors.close();
    await _lobbies.close();
    await _teamDrafts.close();
    await _reactions.close();
    await _chat.close();
    await _teamChat.close();
    await _socialRefusals.close();
    await _coHostSnapshots.close();
    await _guestWifi.close();
    await _deviceChecks.close();
    await _preloads.close();
    await _admissions.close();
    await _joinQueue.close();
    await _clockChanges.close();
    await _collected.close();
  }

  // --------------------------------------------------------------- internals ---

  Uri get _socketUri => sessionSocketUri(baseUri);

  Future<void> _openSocket() async {
    if (_disposed) throw StateError('This client has been disposed.');
    final generation = _connectionGeneration;
    if (isInternetSession(baseUri)) {
      await RoomKeys.load();
      _checkAttempt(generation);
    }
    final roomKey = RoomKeys.of(baseUri);
    if (isInternetSession(baseUri)) {
      final response = await _http
          .get(
            sessionUri(baseUri)
                .replace(path: '${sessionUri(baseUri).path}/status'),
            headers: RelaySignIns.headersFor(baseUri),
          )
          .timeout(const Duration(seconds: 5));
      _checkAttempt(generation);
      if (response.statusCode == 410) {
        final payload = jsonDecode(response.body);
        if (payload is Map<String, dynamic> &&
            payload['service'] == 'quizmo-room' &&
            payload['open'] == false) {
          throw JoinRejectedException(
            'hostClosed',
            'The host has closed this room. Join a new room to continue.',
          );
        }
      }
      // Asked before anything is said: name and code of a guest without the
      // key must not reach the server.
      if (roomKey == null &&
          (saysSealed(baseUri) ||
              response.statusCode == 200 &&
                  response.body.contains('"sealed":true'))) {
        throw JoinRejectedException(
          kRoomCodeNeeded,
          roomCodeMessages[kRoomCodeNeeded]!,
        );
      }
    }
    // The host's own views reach a room behind the sign-in of an app (#229).
    final signIn = RelaySignIns.headersFor(baseUri);
    final channel = signIn.isEmpty
        ? WebSocketChannel.connect(_socketUri)
        : connectWithOrigin(_socketUri, baseUri, headers: signIn);
    _channel = channel;
    // A new socket starts without a roster; the host sends it whole.
    _gameJson = const {};
    _gameRevision = null;
    _roster = const {};
    _rosterRevision = null;
    _hostTakesAvatars = false;
    _sentAvatar = null;
    _clockIsFresh();
    _stopSeries();
    _releaseRun = null;
    _readyPending = false;
    _held.clear();
    try {
      await channel.ready.timeout(const Duration(seconds: 5));
    } on Object {
      // It never opened: there is no goodbye to send and nothing to wait for.
      if (_channel == channel) _channel = null;
      unawaited(closeSocket(channel));
      rethrow;
    }
    _checkAttempt(generation);
    final sealed = roomKey == null
        ? null
        : SealedGuestEnd(
            frames: channel.stream,
            send: channel.sink.add,
            roomKey: roomKey,
            prologue: roomPrologue(baseUri, baseUri.pathSegments[1]),
            onDamaged: () => unawaited(closeSocket(channel)),
          );
    _sealed = sealed;
    _socketSubscription = (sealed?.frames ?? channel.stream).listen(
      (frame) {
        if (_channel == channel) _onFrame(frame);
      },
      onDone: () {
        if (_channel == channel) _onSocketClosed();
      },
      onError: (Object error) {
        if (_channel != channel) return;
        _failJoin(error);
        _lastError = error;
        _emitStatus(QuizClientStatus.failed, reason: 'transport error');
      },
    );
  }

  void _checkAttempt(int generation) {
    if (_disposed || generation != _connectionGeneration) {
      throw _Cancelled();
    }
  }

  Future<void> _handshake({required int probes}) async {
    final generation = _connectionGeneration;
    final endpoint = baseUri.replace(path: '/api/sync-time');
    for (var probe = 0; probe < probes; probe++) {
      final sentAt = _now();
      final response = await _http
          .post(
            endpoint,
            headers: const {'content-type': 'application/json'},
            body: jsonEncode({'clientSentAtMicros': sentAt}),
          )
          .timeout(const Duration(seconds: 5));
      _checkAttempt(generation);
      final receivedAt = _now();
      if (response.statusCode != 200) {
        throw StateError('Clock sync failed with HTTP ${response.statusCode}.');
      }
      clock.add(
        ClockSample.fromResponse(
          jsonDecode(response.body) as JsonMap,
          clientReceivedAtMicros: receivedAt,
        ),
      );
      // A short pause spreads the probes over different queueing conditions.
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
  }

  void _probeOverSocket() {
    unawaited(checkConnection());
  }

  /// Notices that the device slept (its steady clock may have stood still)
  /// or that its clock was set, and asks for a fresh estimate then (#233).
  void _noticeSleep() {
    final wall = _wallClock;
    if (wall == null) return;
    final lead = wall() - _now();
    final before = _wallLead;
    _wallLead = lead;
    if (before == null || (lead - before).abs() < 250000) return;
    if (_status != QuizClientStatus.connected || _channel == null) return;
    _staleSince = _now();
    log.add(
      DiagnosticKind.clock,
      'The device slept or its clock was set: '
      '${formatSignedMicrosAsMillis(lead - before)}',
      level: DiagnosticLevel.warning,
    );
    final channel = _channel;
    _staleTimer?.cancel();
    // A connection that died in the sleep answers nothing.
    _staleTimer = Timer(const Duration(seconds: 5), () {
      if (_channel != channel || channel == null) return;
      _onSocketClosed(reason: 'no answer after the device woke up');
      unawaited(closeSocket(channel));
    });
    _startSeries();
  }

  /// Measures the clock with a series of probes; the host hears the result.
  void _startSeries() {
    _probeTimer?.cancel();
    _probesLeft = probesPerSeries - 1;
    _send(SyncPing(clientSentAtMicros: _now()));
  }

  void _stopSeries() {
    _probeTimer?.cancel();
    _probesLeft = 0;
  }

  /// Goes on after an answered probe; returns whether the series is over.
  bool _continueSeries() {
    if (_probesLeft <= 0) return true;
    _probesLeft--;
    _probeTimer?.cancel();
    _probeTimer = Timer(_probeGap, () {
      if (_channel != null) _send(SyncPing(clientSentAtMicros: _now()));
    });
    return false;
  }

  void _clockIsFresh() {
    _staleSince = null;
    _staleTimer?.cancel();
    _staleTimer = null;
  }

  /// Runs [send] now, or once the clock is measured again: what the player
  /// does right after the device woke up must not be stamped wrongly.
  void _whenSynced(void Function() send) {
    if (_channel == null) throw StateError('No connection to the host.');
    _noticeSleep();
    _staleSince == null && _held.isEmpty ? send() : _held.add(send);
  }

  Future<void> checkConnection() async {
    if (_status != QuizClientStatus.connected) return;
    var reason = 'nothing heard from the host for 30 s';
    _noticeSleep();
    final channel = _channel;
    if (_now() - _lastFrameAt <= const Duration(seconds: 30).inMicroseconds) {
      try {
        if (_probeTimer?.isActive ?? false) return;
        _startSeries();
        return;
      } on StateError catch (error) {
        _lastError = error;
        reason = 'the connection is gone';
      }
    }
    _onSocketClosed(reason: reason);
    await closeSocket(channel);
  }

  void _send(ClientMessage message) {
    final channel = _channel;
    if (channel == null) throw StateError('No connection to the host.');
    // With a key nothing ever leaves the device in the clear.
    if (_sealed case final sealed?) {
      sealed.add(message.encode());
    } else {
      channel.sink.add(message.encode());
    }
  }

  /// What this socket holds when the host sends deltas (#152): the guest
  /// game as JSON without its players, and the roster.
  JsonMap _gameJson = const {};
  int? _gameRevision;
  Map<String, Player> _roster = const {};
  int? _rosterRevision;

  /// [message] with its whole game: a delta frame carries only the changed
  /// fields and no players. A delta that does not start from what is held
  /// here (should not happen on one ordered socket) is applied all the same
  /// and the whole game is asked for.
  GameSnapshotMessage? _withDeltas(GameSnapshotMessage message) {
    final gameDelta = message.gameDelta;
    final rosterDelta = message.roster;
    if (gameDelta == null && rosterDelta == null) return message;
    final behind =
        (gameDelta != null &&
            gameDelta.base != null &&
            gameDelta.base != _gameRevision) ||
        (rosterDelta != null &&
            !rosterDelta.isFull &&
            rosterDelta.base != _rosterRevision);
    if (behind) _askForWholeGame();
    var game = message.game;
    if (gameDelta != null) {
      _gameJson = gameDelta.applyTo(_gameJson, message.rawGame ?? const {});
      _gameRevision = gameDelta.revision;
      try {
        game = GameState.fromJson(_gameJson);
      } on JsonContractException {
        // A merge that does not read: wait for the whole game.
        _gameRevision = null;
        _askForWholeGame();
        return null;
      }
    }
    if (rosterDelta != null) {
      _roster = rosterDelta.applyTo(_roster);
      _rosterRevision = rosterDelta.revision;
      game = game.copyWith(players: _roster);
    }
    return GameSnapshotMessage(
      game,
      ownSubmissionAccepted: message.ownSubmissionAccepted,
      answers: message.answers,
      mediaKeys: message.mediaKeys,
    );
  }

  void _askForWholeGame() {
    try {
      _send(const SnapshotResyncRequest());
    } on Object {
      // The socket is gone; the next one starts with everything.
    }
  }

  void _onFrame(dynamic frame) {
    if (frame is! String) return;
    _noticeSleep();
    _lastFrameAt = _now();
    final ServerMessage message;
    try {
      message = ServerMessage.decode(frame);
    } on Object {
      return;
    }

    switch (message) {
      case WelcomeMessage(:final serverName):
        _serverName = serverName;
      case JoinAcceptedMessage(
        :final playerId,
        :final resumeToken,
        :final accessToken,
        :final avatars,
      ):
        _accessToken = accessToken;
        _awaitingApproval = false;
        _admissions.add(false);
        _leaveQueue();
        _inLobby = false;
        _playerId = playerId;
        _resumeToken = resumeToken;
        _hostTakesAvatars = avatars;
        // A picture sent with the request was only shown to the host.
        _sentAvatar = null;
        _joinCompleter?.complete();
        _joinCompleter = null;
        _emitStatus(QuizClientStatus.connected);
      case UploadDoneMessage(:final uploadId, :final assetId):
        final done = _uploads[uploadId];
        if (done != null && !done.isCompleted) done.complete(assetId);
      case CoHostAcceptedMessage(:final rights):
        _coHostRights = rights;
        _joinCompleter?.complete();
        _joinCompleter = null;
        _emitStatus(QuizClientStatus.connected);
      case CoHostSnapshotMessage():
        if (!_coHostSnapshots.isClosed) _coHostSnapshots.add(message);
      case WatchAcceptedMessage(:final accessToken, :final memePictures):
        _accessToken = accessToken;
        _hostServesMemes = memePictures;
        _joinCompleter?.complete();
        _joinCompleter = null;
        _emitStatus(QuizClientStatus.connected);
      case AdmissionPendingMessage(:final avatars):
        _awaitingApproval = true;
        _admissions.add(true);
        _hostTakesAvatars = avatars;
        offerAvatar();
      case JoinQueuedMessage():
        // Only an answer to the own join request counts.
        if (_joinCompleter == null) break;
        _queuedAt = _now();
        if (!_joinQueue.isClosed) _joinQueue.add(message);
      case LobbySnapshotMessage():
        if (!_lobbies.isClosed) _lobbies.add(message);
        if (_awaitingLobby) {
          _awaitingLobby = false;
          _joinCompleter?.complete();
          _joinCompleter = null;
          _emitStatus(QuizClientStatus.connected);
        }
      case SyncPong(:final clientSentAtMicros, :final hostTimeMicros):
        if (_staleSince case final since?) {
          // Asked before the device slept: the time in between is unknown.
          if (clientSentAtMicros < since) break;
          _clockIsFresh();
          clock.reset();
        }
        clock.add(
          ClockSample(
            clientSentAtMicros: clientSentAtMicros,
            hostTimeMicros: hostTimeMicros,
            clientReceivedAtMicros: _now(),
          ),
        );
        final probe = _syncProbe;
        _syncProbe = null;
        if (probe != null && !probe.isCompleted) probe.complete();
        final seriesOver = _continueSeries();
        if (seriesOver) {
          _logClock();
          _send(
            ClockReport(
              clockOffsetMicros: clock.clockOffsetMicros,
              roundTripMicros: clock.roundTripMicros,
              jitterMicros: clock.jitterMicros,
            ),
          );
          if (_readyPending) {
            _readyPending = false;
            _send(BuzzerReadyMessage(_releaseRun!));
          }
        }
        if (!_clockChanges.isClosed) _clockChanges.add(null);
        // The first answer after waking up may be a slow one.
        if (!seriesOver && clock.roundTripMicros > 20000) break;
        final held = [..._held];
        _held.clear();
        for (final send in held) {
          send();
        }
      case GuestWifiMessage(:final wifi):
        if (!_guestWifi.isClosed) _guestWifi.add(wifi);
      case DeviceCheckMessage(:final checkId):
        if (!_deviceChecks.isClosed) _deviceChecks.add(checkId);
      case MediaGrantsMessage(grants: final received):
        // Only an encrypted connection may hand over keys.
        if (_sealed != null) grants.add(received);
      case MediaPreloadMessage(:final manifest):
        if (!_preloads.isClosed) _preloads.add(manifest);
      case GameSnapshotMessage():
        final snapshot = _withDeltas(message);
        if (snapshot == null) break;
        _logPhase(snapshot.game);
        if (!_games.isClosed) _games.add(snapshot.game);
        _prepareBuzzer(snapshot.game);
        if (!_snapshots.isClosed) _snapshots.add(snapshot);
        // Switched off by the host: everything is forgotten there, so the
        // picture goes again when it is allowed again.
        if (!snapshot.game.allowAvatars) {
          _sentAvatar = null;
        } else if (_playerId != null) {
          offerAvatar();
        }
      case TeamDraftsMessage():
        if (!_teamDrafts.isClosed) _teamDrafts.add(message);
      case ReactionsMessage(:final reactions):
        if (!_reactions.isClosed) _reactions.add(reactions);
      case ChatMessage(:final entries):
        if (!_chat.isClosed) _chat.add(entries);
      case TeamChatMessage(:final entries):
        if (!_teamChat.isClosed) _teamChat.add(entries);
      // A refused reaction or chat message is no join or session error.
      case ProtocolErrorMessage(:final code)
          when SocialRefusal.values.any((refusal) => refusal.name == code):
        log.add(DiagnosticKind.refused, 'The host refused: $code');
        if (!_socialRefusals.isClosed) _socialRefusals.add(code);
      case DiagnosticsMessage():
        _onDiagnostics(message);
      case ProtocolErrorMessage():
        log.add(
          DiagnosticKind.refused,
          'The host refused: ${message.code}',
          level: DiagnosticLevel.warning,
        );
        _awaitingApproval = false;
        _admissions.add(false);
        _leaveQueue();
        if (!_errors.isClosed) _errors.add(message);
        final rejection = JoinRejectedException(message.code, message.message);
        // A refusal can come before the join request is even sent (a full
        // room refuses the socket itself): the attempt under way ends with
        // it instead of a timeout that looks like an unreachable host.
        if (_joinCompleter == null && _status == QuizClientStatus.connecting) {
          _earlyRejection = rejection;
          final probe = _syncProbe;
          _syncProbe = null;
          if (probe != null && !probe.isCompleted) {
            probe.completeError(rejection);
          }
        }
        _failJoin(rejection);
        if (message.code == 'hostClosed') {
          _resyncTimer?.cancel();
          _emitStatus(QuizClientStatus.closed);
        }
    }
  }

  void _onSocketClosed({String? reason}) {
    final code = _channel?.closeCode;
    final roomClosed = code == 3001 || _status == QuizClientStatus.closed;
    _resyncTimer?.cancel();
    _resyncTimer = null;
    _clockIsFresh();
    _stopSeries();
    _held.clear();
    _channel = null;
    _failJoin(StateError('The host closed the connection.'));
    if (_status != QuizClientStatus.disconnected) {
      _emitStatus(
        roomClosed ? QuizClientStatus.closed : QuizClientStatus.disconnected,
        reason:
            reason ??
            (roomClosed
                ? 'the room is closed'
                : 'the connection closed, code ${code ?? 'none'}'),
      );
    }
  }

  /// Aborts a pending join so `connect` does not hang on a dead socket.
  void _failJoin(Object error) {
    final completer = _joinCompleter;
    _joinCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.completeError(error);
    }
  }

  void _emitStatus(QuizClientStatus status, {String? reason}) {
    if (status == QuizClientStatus.connecting) log.beginSession(baseUri);
    _logStatus(status, reason);
    _status = status;
    if (!_statuses.isClosed) _statuses.add(status);
  }

  void _logStatus(QuizClientStatus status, String? reason) {
    if (status == _status && reason == null) return;
    final failed = status == QuizClientStatus.failed;
    final why = [
      ?reason,
      if (failed)
        switch (_lastError) {
              final JoinRejectedException refusal => 'refused: ${refusal.code}',
              final error? => describeError(error),
              null => null,
            } ??
            'unknown',
      if (reason == null && status == QuizClientStatus.disconnected)
        'left on purpose',
    ];
    log.add(
      DiagnosticKind.connection,
      '${status.name}${why.isEmpty ? '' : ' (${why.join(', ')})'}',
      level: failed || (reason != null && status != QuizClientStatus.closed)
          ? DiagnosticLevel.warning
          : DiagnosticLevel.info,
    );
  }
}
