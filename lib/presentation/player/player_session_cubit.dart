/// Player side controller wrapping the pure Dart [QuizClient].
library;

import '../../core/net/block_grants.dart';
import '../../core/net/media_preloader.dart';
import '../common/round_countdown.dart' show remainingAnswerTime;
import '../common/touch_age.dart';
import '../settings/avatar_settings.dart';
import '../settings/media_preload_settings.dart';

import 'dart:async';
import 'dart:typed_data';

import 'package:bloc/bloc.dart';
import 'package:crypto/crypto.dart';
import 'package:equatable/equatable.dart';

import '../../core/models/models.dart';
import '../../core/engine/meme_action_events.dart';
import '../../core/engine/quiz_engine_event.dart';
import '../../core/sync/clock.dart';
import '../../core/net/quiz_client.dart';
import '../../core/net/retry_backoff.dart';
import '../../core/net/room_keys.dart';
import '../../core/net/sealed_channel.dart'
    show kRoomCodeNeeded, kRoomCodeWrong;
import '../../core/net/session_uri.dart';
import '../../core/protocol/messages.dart';
import 'player_session_store.dart';

enum SubmissionStatus { idle, sending, accepted, uncertain, rejected }

/// UI state of the player screens.
final class PlayerSessionState extends Equatable {
  /// Creates a player session state.
  const PlayerSessionState({
    this.status = QuizClientStatus.disconnected,
    this.game,
    this.playerId,
    this.serverName,
    this.error,
    this.clockOffsetMicros = 0,
    this.roundTripMicros = 0,
    this.lastSubmittedOptionId,
    this.hasBuzzed = false,
    this.lobby,
    this.waitingForApproval = false,
    this.submissionStatus = SubmissionStatus.idle,
    this.answers,
    this.deviceCheckId,
    this.logCollected = false,
    this.chat = const [],
    this.teamChat = const [],
    this.socialRefusal,
    this.joinQueue,
    this.needsRoomCode = false,
  });

  /// Whether the room is encrypted and this device has no (or the wrong)
  /// room code (#228).
  final bool needsRoomCode;

  /// The place in the host's line while many devices join at once (#152);
  /// `null` otherwise.
  final JoinQueuedMessage? joinQueue;

  /// Connection lifecycle.
  final QuizClientStatus status;

  /// Latest redacted snapshot pushed by the host.
  final GameState? game;

  /// Server assigned identifier of this player.
  final String? playerId;

  /// Friendly name of the host.
  final String? serverName;

  /// Message of the last failure.
  final String? error;

  /// Measured `client - host` clock offset.
  final int clockOffsetMicros;

  /// Round trip time backing the offset.
  final int roundTripMicros;

  /// Whether [next] only carries another measurement of the clock, which
  /// comes several times every ten seconds: the numbers on screen follow on
  /// their own, the page stays as it is (#216). A buzzer that is about to
  /// open and the reaction game time themselves by that clock while they are
  /// built, so there every measurement counts.
  bool onlyClockMoved(PlayerSessionState next) =>
      identical(game, next.game) &&
      game?.round.release == null &&
      game?.warmup == null &&
      (roundTripMicros == 0) == (next.roundTripMicros == 0) &&
      copyWith(
            clockOffsetMicros: next.clockOffsetMicros,
            roundTripMicros: next.roundTripMicros,
          ) ==
          next;

  /// Option this client already sent for the running round.
  final String? lastSubmittedOptionId;

  /// Whether this client already buzzed in the running round.
  final bool hasBuzzed;
  final LobbySnapshotMessage? lobby;
  final bool waitingForApproval;
  final SubmissionStatus submissionStatus;

  /// The own answers and those of the team in the running round.
  final PlayerAnswers? answers;

  /// Whether the own team gives one answer together in the running round.
  bool get sharesTeamAnswer => game?.sharedAnswerTeamOf(playerId) != null;

  /// Whether the player may send an answer now: the first one, or in a team
  /// also one that replaces the answer of the team.
  bool get mayEditAnswer =>
      isConnected &&
      roundStatus.acceptsInput &&
      mayAnswerQuestion &&
      (sharesTeamAnswer
          ? mayAnswerPoker && !(answers?.isFinal ?? false)
          : lastSubmittedOptionId == null);

  /// Running device check of the host's technical check that this device
  /// has not confirmed yet; `null` otherwise.
  final String? deviceCheckId;

  /// Whether the host gets the technical log of this device (#227).
  final bool logCollected;

  /// The chat of the session (#112), oldest first.
  final List<ChatEntry> chat;

  /// The chat of the own team (#189), oldest first.
  final List<ChatEntry> teamChat;

  /// Code of the last refused reaction or chat message, if any.
  final String? socialRefusal;
  bool get isChoosingTeam =>
      lobby != null &&
      playerId == null &&
      (status == QuizClientStatus.connected ||
          status == QuizClientStatus.connecting);

  /// Whether the socket is open and the join was accepted.
  bool get isConnected =>
      status == QuizClientStatus.connected && playerId != null;

  /// The question currently on stage.
  /// The question on stage as this player's team sees it: without the
  /// options a "reduce options" joker of the team hid (schema 20).
  Question? get question {
    final question = game?.round.question;
    final hidden = game?.jokers?.hiddenOptionsFor(me?.teamId) ?? const {};
    return hidden.isEmpty ? question : question?.withoutOptions(hidden);
  }

  /// The round lifecycle position reported by the host.
  RoundStatus get roundStatus => game?.round.status ?? RoundStatus.idle;

  /// This player's entry in the broadcast snapshot.
  Player? get me {
    final id = playerId;
    return id == null ? null : game?.players[id];
  }

  /// Current score of this player; with teams the score of the own team,
  /// because points belong to the team.
  int get myScore {
    final game = this.game;
    if (game == null || playerId == null) return 0;
    if (game.poker case final poker?) return poker.chips[me?.teamId] ?? 0;
    return game.mode is TeamMode
        ? game.teamScores[me?.teamId] ?? 0
        : game.scores.scoreOf(playerId!);
  }

  bool get mayAnswerQuestion => game?.mayAnswerQuestion(playerId) ?? false;

  bool get mayAnswerPoker {
    final poker = game?.poker;
    if (poker == null) return true;
    return !poker.betting &&
        me?.teamId != null &&
        ((poker.wagers[me?.teamId] ?? 0) > 0 ||
            (poker.chips[me?.teamId] ?? 0) == 0) &&
        !poker.settledTeamIds.contains(me?.teamId);
  }

  /// Estimated one way latency to the host.
  Duration get latency => Duration(microseconds: roundTripMicros ~/ 2);

  /// Returns a copy with the given fields replaced.
  PlayerSessionState copyWith({
    QuizClientStatus? status,
    GameState? game,
    String? playerId,
    String? serverName,
    String? error,
    int? clockOffsetMicros,
    int? roundTripMicros,
    String? lastSubmittedOptionId,
    bool? hasBuzzed,
    bool clearError = false,
    bool clearSubmission = false,
    LobbySnapshotMessage? lobby,
    bool? waitingForApproval,
    SubmissionStatus? submissionStatus,
    Object? answers = _unset,
    String? deviceCheckId,
    bool? logCollected,
    bool clearDeviceCheck = false,
    List<ChatEntry>? chat,
    List<ChatEntry>? teamChat,
    Object? socialRefusal = _unset,
    Object? joinQueue = _unset,
    bool? needsRoomCode,
  }) => PlayerSessionState(
    needsRoomCode: needsRoomCode ?? this.needsRoomCode,
    joinQueue: identical(joinQueue, _unset)
        ? this.joinQueue
        : joinQueue as JoinQueuedMessage?,
    chat: chat ?? this.chat,
    teamChat: teamChat ?? this.teamChat,
    socialRefusal: identical(socialRefusal, _unset)
        ? this.socialRefusal
        : socialRefusal as String?,
    status: status ?? this.status,
    game: game ?? this.game,
    playerId: playerId ?? this.playerId,
    serverName: serverName ?? this.serverName,
    error: clearError ? null : error ?? this.error,
    clockOffsetMicros: clockOffsetMicros ?? this.clockOffsetMicros,
    roundTripMicros: roundTripMicros ?? this.roundTripMicros,
    lastSubmittedOptionId: clearSubmission
        ? null
        : lastSubmittedOptionId ?? this.lastSubmittedOptionId,
    hasBuzzed: clearSubmission ? false : hasBuzzed ?? this.hasBuzzed,
    lobby: lobby ?? this.lobby,
    waitingForApproval: waitingForApproval ?? this.waitingForApproval,
    submissionStatus:
        submissionStatus ??
        (clearSubmission ? SubmissionStatus.idle : this.submissionStatus),
    answers: identical(answers, _unset)
        ? this.answers
        : answers as PlayerAnswers?,
    deviceCheckId: clearDeviceCheck
        ? null
        : deviceCheckId ?? this.deviceCheckId,
    logCollected: logCollected ?? this.logCollected,
  );

  @override
  List<Object?> get props => [
    status,
    game,
    playerId,
    serverName,
    error,
    clockOffsetMicros,
    roundTripMicros,
    lastSubmittedOptionId,
    hasBuzzed,
    lobby,
    waitingForApproval,
    submissionStatus,
    answers,
    deviceCheckId,
    logCollected,
    chat,
    teamChat,
    socialRefusal,
    joinQueue,
    needsRoomCode,
  ];
}

const Object _unset = Object();

RetryBackoff _defaultReconnectBackoff() => RetryBackoff(
  base: const Duration(seconds: 2),
  max: const Duration(seconds: 15),
);

/// Drives one player client: handshake, join, buzz and answer.
class PlayerSessionCubit extends Cubit<PlayerSessionState> {
  /// Creates a disconnected session controller.
  PlayerSessionCubit({
    PlayerSessionStore? store,
    QuizClient Function(Uri)? createClient,
    RetryBackoff? reconnectBackoff,
    int Function() touchAgeMicros = takeTouchAgeMicros,
  }) : _touchAgeMicros = touchAgeMicros,
       _store = store ?? PlayerSessionStore(),
       _reconnectBackoff = reconnectBackoff ?? _defaultReconnectBackoff(),
       _createClient = createClient ?? ((host) => QuizClient(baseUri: host)),
       _localSend = null,
       _localNow = null,
       _localAnswers = null,
       super(const PlayerSessionState()) {
    final settings = MediaPreloadSettings.instance;
    unawaited(settings.load());
    _preloadSettingChanged();
    settings.enabled.addListener(_preloadSettingChanged);
    settings.maxMegabytes.addListener(_preloadSettingChanged);
    unawaited(_avatarSettings.load());
    _avatarSettings.changes.addListener(_avatarChanged);
  }

  /// The own picture (#167) goes along to every host.
  final _avatarSettings = AvatarSettings.instance;
  void _avatarChanged() => _client?.offerAvatar();

  /// Media of the quiz, preloaded encrypted in the lobby. Kept across
  /// reconnects; a new session replaces them.
  final MediaPreloader preloader = MediaPreloader();

  /// What the host lets this device open of an encrypted room (#228), across
  /// reconnects.
  final BlockGrants blockGrants = BlockGrants();
  late final _preloadLink = MediaPreloadLink(preloader);

  void _preloadSettingChanged() {
    final settings = MediaPreloadSettings.instance;
    preloader
      ..setEnabled(settings.enabled.value)
      ..setMaxBytes(settings.maxBytes);
  }

  PlayerSessionCubit.local({
    required String playerId,
    required GameState initialGame,
    required Stream<GameState> snapshots,
    required void Function(QuizEngineEvent) send,
    required NowMicros now,
    PlayerAnswers Function()? answers,
    Stream<void>? draftChanges,
    Stream<List<ChatEntry>>? chat,
    List<ChatEntry> initialChat = const [],
    List<ChatEntry> Function()? teamChat,
    Stream<void>? teamChatChanges,
    Stream<List<Reaction>>? reactions,
    int Function() touchAgeMicros = takeTouchAgeMicros,
  }) : _touchAgeMicros = touchAgeMicros,
       _store = PlayerSessionStore(),
       _reconnectBackoff = _defaultReconnectBackoff(),
       _createClient = ((host) => QuizClient(baseUri: host)),
       _localSend = send,
       _localNow = now,
       _localAnswers = answers,
       super(
         PlayerSessionState(
           teamChat: teamChat?.call() ?? const [],
           status: QuizClientStatus.connected,
           playerId: playerId,
           game: initialGame,
           chat: initialChat,
         ),
       ) {
    _chatSubscription = chat?.listen((entries) {
      if (!isClosed) emit(state.copyWith(chat: entries));
    });
    void readTeamChat() {
      if (teamChat != null && !isClosed) {
        emit(state.copyWith(teamChat: teamChat()));
      }
    }

    _teamChatSubscription = teamChatChanges?.listen((_) => readTeamChat());
    _reactionSubscription = reactions?.listen(_forwardReactions);
    _onSnapshot(initialGame, answers: _localAnswers?.call());
    _gameSubscription = snapshots.listen((game) {
      _onSnapshot(game, answers: _localAnswers?.call());
      // Another team has another chat.
      readTeamChat();
    });
    _localDraftSubscription = draftChanges?.listen((_) {
      final answers = _localAnswers?.call();
      if (!isClosed && answers != null) emit(state.copyWith(answers: answers));
    });
  }

  final void Function(QuizEngineEvent)? _localSend;
  final NowMicros? _localNow;

  /// How long ago the touch behind the current press happened.
  final int Function() _touchAgeMicros;
  final PlayerAnswers Function()? _localAnswers;
  StreamSubscription<void>? _localDraftSubscription;
  StreamSubscription<TeamDraftsMessage>? _teamDraftsSubscription;
  StreamSubscription<List<ChatEntry>>? _chatSubscription;
  StreamSubscription<void>? _teamChatSubscription;
  StreamSubscription<String>? _socialSubscription;
  StreamSubscription<List<Reaction>>? _reactionSubscription;
  final _reactions = StreamController<List<Reaction>>.broadcast();

  /// Anonymous live reactions of everybody (#131), across reconnects.
  Stream<List<Reaction>> get reactions => _reactions.stream;

  void _forwardReactions(List<Reaction> reactions) {
    if (!_reactions.isClosed) _reactions.add(reactions);
  }

  /// Client timestamp of the answer whose confirmation is awaited.
  int? _pendingTimestamp;
  final PlayerSessionStore _store;
  final QuizClient Function(Uri) _createClient;
  SavedPlayerSession? _saved;
  Timer? _retryTimer;

  /// Pause before a reconnect: 1–2 s after the first loss (as before, at
  /// most 2 s), doubling up to 15 s while the host stays away.
  final RetryBackoff _reconnectBackoff;
  int _reconnectAttempts = 0;
  bool _intentionalDisconnect = false;
  bool _connecting = false;

  /// Counts the calls of [connect]. The player may join another host while
  /// an attempt (or a retry of the last session) still runs; what an older
  /// one reports afterwards must not touch the newer one.
  int _connectCall = 0;
  Timer? _submissionTimer;
  bool _restoringSnapshot = true;

  Future<void> restore({Uri? host}) async {
    final call = _connectCall;
    try {
      final saved = await _store.read();
      if (isClosed ||
          // Somebody joined a host meanwhile.
          call != _connectCall ||
          saved == null ||
          (host == null && saved.use == SavedSessionUse.closed) ||
          (host != null && !samePlayerSession(saved.host, host))) {
        return;
      }
      _saved = saved;
      await connect(baseUri: host ?? saved.host, name: saved.name);
    } on Object catch (error) {
      if (!isClosed) {
        emit(
          state.copyWith(error: 'Sitzung konnte nicht geladen werden: $error'),
        );
      }
    }
  }

  Future<void> _remember() async {
    final client = _client;
    if (client?.playerId == null ||
        client?.resumeToken == null ||
        mediaBaseUri == null) {
      return;
    }
    _saved = SavedPlayerSession(
      host: _baseUri!,
      name: _joiningName,
      playerId: client!.playerId!,
      token: client.resumeToken!,
    );
    try {
      await _store.save(_saved!);
    } on Object catch (error) {
      if (!isClosed) {
        emit(
          state.copyWith(
            error:
                'Automatischer Reconnect nach Neustart konnte nicht gespeichert werden: $error',
          ),
        );
      }
    }
  }

  /// Tells the next start of the app what to do with this game.
  Future<void> _useSavedAs(SavedSessionUse use) async {
    final saved = _saved;
    if (saved == null || _localSend != null || saved.use == use) return;
    _saved = saved.usedAs(use);
    try {
      await _store.save(_saved!);
    } on Object {
      /* The next start asks the host anyway. */
    }
  }

  void _scheduleReconnect() {
    if (isClosed ||
        _intentionalDisconnect ||
        _saved == null ||
        _connecting ||
        _retryTimer != null) {
      return;
    }
    // Every device of a room loses a hiccuping host at the same moment: the
    // pause grows with every failed attempt and is spread at random, so
    // they do not all come back at once (#152).
    _retryTimer = Timer(_reconnectBackoff.delayFor(++_reconnectAttempts), () {
      _retryTimer = null;
      // A retry must never tear down a connection that came back meanwhile.
      if (_client?.status == QuizClientStatus.connected) return;
      unawaited(_reconnect());
    });
    emit(state.copyWith(status: QuizClientStatus.reconnecting));
  }

  Future<void> _reconnect() async {
    final client = _client;
    final saved = _saved;
    final call = _connectCall;
    if (client == null ||
        saved == null ||
        _connecting ||
        isClosed ||
        _intentionalDisconnect) {
      return;
    }
    _connecting = true;
    try {
      await client.connect(
        name: saved.name,
        resumePlayerId: saved.playerId,
        resumeToken: saved.token,
      );
      if (!isClosed && call == _connectCall) {
        emit(state.copyWith(clearError: true));
      }
    } on Object catch (error) {
      if (call != _connectCall) return;
      if (error is JoinRejectedException && error.code == 'hostClosed') {
        _stopForClosedRoom(error.message);
        return;
      }
      if (_isAboutRoomCode(error)) {
        _stopForRoomCode(error as JoinRejectedException);
        return;
      }
      if (!isClosed && !_intentionalDisconnect) {
        emit(
          state.copyWith(
            error: mediaBaseUri != null && isInternetSession(mediaBaseUri!)
                ? 'Connection interrupted. Reconnecting to the room...'
                : 'Verbindung unterbrochen. Erneuter Versuch ...',
          ),
        );
      }
    } finally {
      if (call == _connectCall) {
        _connecting = false;
        // The client status is synchronous; the cubit state only follows once
        // the status stream delivered "connected", so checking it here would
        // schedule a retry that drops the working connection again.
        if (!isClosed && client.status != QuizClientStatus.connected) {
          _scheduleReconnect();
        }
      }
    }
  }

  void resume() {
    if (state.isConnected) {
      unawaited(_client?.checkConnection());
    } else {
      _retryTimer?.cancel();
      _retryTimer = null;
      unawaited(_reconnect());
    }
  }

  QuizClient? _client;
  Uri? _baseUri;
  Uri? get mediaBaseUri => _client?.mediaBaseUri ?? _baseUri;

  /// The address the device connects (or last connected) to.
  Uri? get hostUri => _baseUri;

  /// `<playerId>:<resume token>` of this device's player, the proof the LAN
  /// host asks for beside the socket (meme pictures and sets, #209, #211);
  /// `null` before the join.
  String? get playerCredential {
    final client = _client;
    final id = client?.playerId;
    final token = client?.resumeToken;
    return id == null || token == null ? null : '$id:$token';
  }

  /// How long a first connection may take before it is given up (#132).
  static const connectAttemptLimit = Duration(seconds: 30);

  /// What the player reads when the host cannot be reached (#132).
  static const unreachableMessage =
      'Keine Verbindung zum Host. Prüfe die Adresse, ob du im selben WLAN bist wie der Host, und ob eine Firewall oder ein VPN die Verbindung blockiert. Dann erneut versuchen.';

  Timer? _attemptLimit;

  /// Current host time estimated through the clock synchronisation.
  int hostNowMicros() =>
      _localNow?.call() ?? steadyNowMicros() - state.clockOffsetMicros;

  /// Whether the time limit is over on the host clock, before the host's own
  /// word for it arrives: what comes now does not count any more (#235).
  bool get timeIsUp => _timeIsUpAt(hostNowMicros());

  bool _timeIsUpAt(int hostMicros) {
    final game = state.game;
    return game != null &&
        !game.recoveryPaused &&
        !game.round.hasSoftTimer &&
        remainingAnswerTime(game, hostMicros, teamId: state.me?.teamId) ==
            Duration.zero;
  }

  StreamSubscription<GameState>? _gameSubscription;
  StreamSubscription<GameSnapshotMessage>? _snapshotSubscription;
  StreamSubscription<void>? _clockSubscription;
  StreamSubscription<QuizClientStatus>? _statusSubscription;
  StreamSubscription<ProtocolErrorMessage>? _errorSubscription;
  StreamSubscription<LobbySnapshotMessage>? _lobbySubscription;
  StreamSubscription<bool>? _admissionSubscription;
  StreamSubscription<JoinQueuedMessage?>? _queueSubscription;
  StreamSubscription<String?>? _deviceCheckSubscription;
  StreamSubscription<bool>? _logSubscription;
  String _joiningName = '';
  String? _lastQuestionId;
  int? _lastRoundStart;

  /// Connects to the host at [baseUri] and joins as [name].
  Future<void> connect({
    required Uri baseUri,
    required String name,
    String? teamId,
    String? joinCode,
    bool lobbyOnly = false,
  }) async {
    final call = ++_connectCall;
    await _teardown();
    if (isClosed || call != _connectCall) return;
    _intentionalDisconnect = false;
    _connecting = true;
    if (_saved == null) {
      try {
        _saved = await _store.read();
      } on Object {
        /* Storage failures are reported when saving. */
      }
    }
    if (isClosed || call != _connectCall) return;
    if (_saved == null ||
        !samePlayerSession(_saved!.host, baseUri) ||
        _saved?.name != name) {
      _saved = null;
    }
    // Looking for the last session is not a join the player waits for: the
    // join form stays usable meanwhile.
    emit(
      PlayerSessionState(
        status: _saved == null
            ? QuizClientStatus.connecting
            : QuizClientStatus.reconnecting,
      ),
    );

    _baseUri = baseUri;
    // A first connection is given up after a while; a known session keeps
    // trying (the host may be back any moment).
    _attemptLimit?.cancel();
    if (_saved == null) {
      _attemptLimit = Timer(connectAttemptLimit, () => _giveUp(baseUri));
    }
    final client = _createClient(baseUri);
    _client = client;
    client.avatar = () => _avatarSettings.current;
    client.grants = blockGrants;
    if (_localSend == null) _preloadLink.attach(client);
    _joiningName = name;
    _lobbySubscription = client.lobbies.listen((lobby) {
      if (!isClosed) emit(state.copyWith(lobby: lobby));
    });
    _admissionSubscription = client.admissions.listen((waiting) {
      if (!isClosed) emit(state.copyWith(waitingForApproval: waiting));
    });
    _queueSubscription = client.joinQueue.listen((queue) {
      if (!isClosed && state.joinQueue != queue) {
        emit(state.copyWith(joinQueue: queue));
      }
    });
    _logSubscription = client.logCollected.listen((collected) {
      if (!isClosed) emit(state.copyWith(logCollected: collected));
    });
    _deviceCheckSubscription = client.deviceChecks.listen((checkId) {
      if (isClosed) return;
      emit(
        checkId == null
            ? state.copyWith(clearDeviceCheck: true)
            : state.copyWith(deviceCheckId: checkId),
      );
    });

    _clockSubscription = client.clockChanges.listen((_) {
      if (isClosed) return;
      emit(
        state.copyWith(
          clockOffsetMicros: client.clock.clockOffsetMicros,
          roundTripMicros: client.clock.roundTripMicros,
        ),
      );
    });
    _chatSubscription = client.chat.listen((entries) {
      if (!isClosed) emit(state.copyWith(chat: entries));
    });
    _teamChatSubscription = client.teamChat.listen((entries) {
      if (!isClosed) emit(state.copyWith(teamChat: entries));
    });
    _reactionSubscription = client.reactions.listen(_forwardReactions);
    _socialSubscription = client.socialRefusals.listen((code) {
      if (!isClosed) emit(state.copyWith(socialRefusal: code));
    });
    _teamDraftsSubscription = client.teamDrafts.listen((message) {
      final round = state.game?.round;
      if (isClosed ||
          round?.question?.id != message.questionId ||
          round?.startedAtHostMicros != message.roundStartedAt) {
        return;
      }
      emit(
        state.copyWith(
          answers: (state.answers ?? const PlayerAnswers()).withDrafts(
            message.drafts,
          ),
        ),
      );
    });
    _snapshotSubscription = client.snapshots.listen((snapshot) {
      _onSnapshot(
        snapshot.game,
        accepted: snapshot.ownSubmissionAccepted,
        answers: snapshot.answers,
      );
    });
    _statusSubscription = client.statuses.listen((status) {
      if (isClosed) return;
      if (status == QuizClientStatus.closed) {
        _stopForClosedRoom(
          'The host has closed this room. Join a new room to continue.',
        );
        return;
      }
      if (status != QuizClientStatus.connected) {
        _restoringSnapshot = true;
        // The host may have missed the last input: repeat it afterwards.
        _draftPending = _draft != null;
      }
      emit(
        state.copyWith(
          status:
              _intentionalDisconnect && state.status == QuizClientStatus.closed
              ? QuizClientStatus.closed
              : !_intentionalDisconnect &&
                    _saved != null &&
                    status != QuizClientStatus.connected
              ? QuizClientStatus.reconnecting
              : status,
          playerId: client.playerId,
          serverName: client.serverName,
          clockOffsetMicros: client.clock.clockOffsetMicros,
          roundTripMicros: client.clock.roundTripMicros,
          submissionStatus:
              status != QuizClientStatus.connected &&
                  state.submissionStatus == SubmissionStatus.sending
              ? SubmissionStatus.uncertain
              : null,
        ),
      );
      if (status == QuizClientStatus.connected) {
        _retryTimer?.cancel();
        _retryTimer = null;
        _reconnectAttempts = 0;
      }
      if (status == QuizClientStatus.connected && client.playerId != null) {
        unawaited(_remember());
      }
      if (status == QuizClientStatus.disconnected ||
          status == QuizClientStatus.failed) {
        _scheduleReconnect();
      }
    });
    _errorSubscription = client.errors.listen((error) {
      if (isClosed) return;
      emit(state.copyWith(error: error.message));
      if (error.code == 'invalidTimestamp' || error.code == 'notJoined') {
        _submissionTimer?.cancel();
        emit(state.copyWith(submissionStatus: SubmissionStatus.rejected));
      }
      if (error.code == 'hostClosed') {
        _stopForClosedRoom(error.message);
      }
      if (error.code == 'sessionReplaced') {
        _intentionalDisconnect = true;
        _retryTimer?.cancel();
        _retryTimer = null;
        emit(state.copyWith(status: QuizClientStatus.closed));
      }
      if (error.code == 'kicked' ||
          error.code == 'invalidResume' ||
          error.code == 'banned') {
        _saved = null;
        _intentionalDisconnect = true;
        _retryTimer?.cancel();
        _retryTimer = null;
        unawaited(_forgetRejectedSession(client, error.message));
      }
    });

    try {
      if (_saved case final saved?) {
        await client.connect(
          name: name,
          resumePlayerId: saved.playerId,
          resumeToken: saved.token,
        );
      } else if (lobbyOnly) {
        await client.browseLobby();
      } else {
        await client.connect(name: name, teamId: teamId, joinCode: joinCode);
      }
      if (!isClosed && call == _connectCall && client.playerId != null) {
        emit(
          state.copyWith(
            status: client.status,
            playerId: client.playerId,
            serverName: client.serverName,
            clearError: true,
          ),
        );
        await _remember();
      }
    } on Object catch (error) {
      if (call != _connectCall) return;
      if (error is JoinRejectedException && error.code == 'hostClosed') {
        _stopForClosedRoom(error.message);
        return;
      }
      if (_isAboutRoomCode(error)) {
        _stopForRoomCode(error as JoinRejectedException);
        return;
      }
      if (isClosed || _intentionalDisconnect) return;
      emit(
        state.copyWith(
          status: QuizClientStatus.failed,
          error: error is JoinRejectedException
              ? error.message
              : _saved == null
              // A first connection that fails is a reachability problem
              // (timeout, refused, unknown host): say what to check.
              ? unreachableMessage
              : isInternetSession(baseUri)
              ? 'Connection interrupted. Reconnecting to the room...'
              : '$error',
        ),
      );
    } finally {
      if (call == _connectCall) {
        _attemptLimit?.cancel();
        _attemptLimit = null;
        _connecting = false;
        if (client.status != QuizClientStatus.connected) _scheduleReconnect();
      }
    }
  }

  /// The first connection to [baseUri] took too long: stop trying and say
  /// what to check; joining again is the retry.
  Future<void> _giveUp(Uri baseUri) async {
    _attemptLimit = null;
    if (isClosed ||
        _baseUri != baseUri ||
        state.isConnected ||
        state.waitingForApproval ||
        // In the host's line (#152): the host answers, only later.
        state.joinQueue != null ||
        state.isChoosingTeam) {
      return;
    }
    _intentionalDisconnect = true;
    _retryTimer?.cancel();
    _retryTimer = null;
    await _client?.disconnect();
    if (isClosed) return;
    emit(
      PlayerSessionState(
        status: QuizClientStatus.failed,
        error: unreachableMessage,
      ),
    );
  }

  /// The room is encrypted and the key of this device is missing or wrong:
  /// trying again changes nothing until somebody entered the code. The saved
  /// session stays, so the player comes back with it.
  void _stopForRoomCode(JoinRejectedException refusal) {
    final room = _baseUri;
    if (room != null && refusal.code == kRoomCodeWrong) {
      unawaited(RoomKeys.forget(room));
    }
    if (isClosed) return;
    _intentionalDisconnect = true;
    _retryTimer?.cancel();
    _retryTimer = null;
    _attemptLimit?.cancel();
    emit(
      PlayerSessionState(
        status: QuizClientStatus.failed,
        error: refusal.message,
        needsRoomCode: true,
      ),
    );
  }

  static bool _isAboutRoomCode(Object error) =>
      error is JoinRejectedException &&
      (error.code == kRoomCodeNeeded || error.code == kRoomCodeWrong);

  void _stopForClosedRoom(String message) {
    if (isClosed) return;
    if (_baseUri case final room?) unawaited(RoomKeys.forget(room));
    unawaited(_useSavedAs(SavedSessionUse.closed));
    _intentionalDisconnect = true;
    _retryTimer?.cancel();
    _retryTimer = null;
    _submissionTimer?.cancel();
    emit(
      state.copyWith(
        status: QuizClientStatus.closed,
        error: message,
        submissionStatus: state.submissionStatus == SubmissionStatus.sending
            ? SubmissionStatus.uncertain
            : null,
      ),
    );
  }

  void _beginSubmission({String? optionId, bool buzzer = false}) {
    emit(
      state.copyWith(
        lastSubmittedOptionId: buzzer ? null : optionId ?? 'submitted',
        hasBuzzed: buzzer ? true : null,
        submissionStatus: SubmissionStatus.sending,
        clearError: true,
      ),
    );
    _submissionTimer?.cancel();
    _submissionTimer = Timer(const Duration(seconds: 5), () {
      if (isClosed || state.submissionStatus != SubmissionStatus.sending) {
        return;
      }
      emit(state.copyWith(submissionStatus: SubmissionStatus.uncertain));
      // Rejoin fetches the committed snapshot even when only the confirmation
      // was lost. Never replay a timestamped answer into a later round.
      unawaited(_client?.disconnect());
    });
  }

  Future<void> _forgetRejectedSession(QuizClient client, String message) async {
    try {
      await _store.clear();
    } on Object {
      /* Keep the rejection visible. */
    }
    if (isClosed || _client != client) return;
    await client.disconnect();
    if (!isClosed) {
      emit(PlayerSessionState(status: QuizClientStatus.closed, error: message));
    }
  }

  Future<void> joinTeam({
    String? teamId,
    String? newTeamName,
    String? joinCode,
  }) async {
    final client = _client;
    if (client == null ||
        !state.isChoosingTeam ||
        state.status == QuizClientStatus.connecting) {
      return;
    }
    emit(state.copyWith(clearError: true));
    try {
      await client.connect(
        name: _joiningName,
        teamId: teamId,
        newTeamName: newTeamName,
        joinCode: joinCode,
      );
    } on Object catch (error) {
      if (!isClosed && !_intentionalDisconnect && _client == client) {
        emit(state.copyWith(error: '$error'));
      }
    }
  }

  /// Confirms the host's device check with a tap on this device.
  void confirmDeviceCheck() {
    final checkId = state.deviceCheckId;
    if (checkId == null || !state.isConnected) return;
    _client?.confirmDeviceCheck(checkId);
    emit(state.copyWith(clearDeviceCheck: true));
  }

  void renameTeam(String name) {
    if (!state.isConnected) return;
    emit(state.copyWith(clearError: true));
    if (_localSend case final send?) {
      send(RenameTeamEvent(playerId: state.playerId!, name: name));
    } else {
      _client?.renameTeam(name);
    }
  }

  /// Sends a buzzer press for the question on stage.
  ///
  /// Called from `Listener.onPointerDown`, so the timestamp is taken as close
  /// to the physical touch as the framework allows; what a browser held back
  /// is taken off again (`touch_age_web.dart`).
  ///
  /// In a duel (#234) the same buzzer answers its signal.
  void buzz() {
    final age = _touchAgeMicros();
    if (state.game?.round.duel case final duel?
        when state.isConnected && duel.isPlaying(state.playerId)) {
      final signal = duel.signal;
      if (signal.hasPressed(state.playerId)) return;
      if (_localSend case final send?) {
        send(
          DuelPressEvent(
            playerId: state.playerId!,
            signalAtMicros: signal.signalAtMicros,
            hostTimestampMicros: _localNow!() - age,
          ),
        );
      } else {
        _client!.pressDuel(signal.signalAtMicros, ageMicros: age);
      }
      return;
    }
    final question = state.question;
    if (!state.isConnected ||
        !state.roundStatus.acceptsInput ||
        state.game!.round.lockedOutPlayerIds.contains(state.playerId) ||
        question is! BuzzerQuestion ||
        state.hasBuzzed ||
        _timeIsUpAt(hostNowMicros() - age) ||
        state.game!.round.buzzerHeldAt(hostNowMicros() - age) ||
        !state.mayAnswerQuestion ||
        !state.mayAnswerPoker) {
      return;
    }
    _beginSubmission(buzzer: true);
    if (_localSend case final send?) {
      send(
        BuzzerPressEvent(
          BuzzerPress(
            playerId: state.playerId!,
            questionId: question.id,
            clientTimestampMicros: _localNow!() - age,
            clockOffsetMicros: 0,
          ),
        ),
      );
    } else {
      _deliverSubmission(
        () => _client!.pressBuzzer(question.id, ageMicros: age),
      );
    }
  }

  /// Sends the choice [optionId] for the question on stage.
  void choose(String optionId) {
    final question = state.question;
    if (!state.isConnected ||
        !state.roundStatus.acceptsInput ||
        !state.mayAnswerQuestion ||
        !state.mayAnswerPoker ||
        question is! MultipleChoiceQuestion) {
      return;
    }
    submit(
      (id, timestamp, offset) => MultipleChoiceAnswer(
        playerId: id,
        questionId: question.id,
        clientTimestampMicros: timestamp,
        clockOffsetMicros: offset,
        optionId: optionId,
      ),
      optionId: optionId,
    );
  }

  /// How often changed input is reported at most.
  static const draftInterval = Duration(milliseconds: 300);

  /// The input of the running round that is not reported yet.
  AnswerDraft? _draft;
  bool _draftPending = false;
  Timer? _draftTimer;

  /// Reports changed input that is not sent; [build] is `null` when the input
  /// was cleared. Throttled, the last state always follows.
  void updateDraft(
    AnswerSubmission Function(String playerId, int timestamp, int offset)?
    build,
  ) {
    final question = state.question;
    final startedAt = state.game?.round.startedAtHostMicros;
    final id = state.playerId;
    if (question == null ||
        startedAt == null ||
        id == null ||
        !question.supportsDrafts ||
        !state.roundStatus.acceptsInput ||
        timeIsUp) {
      return;
    }
    final now = _localNow?.call() ?? steadyNowMicros();
    final offset = _localNow == null ? state.clockOffsetMicros : 0;
    _draft = AnswerDraft(
      playerId: id,
      questionId: question.id,
      roundStartedAt: startedAt,
      clientTimestampMicros: now,
      clockOffsetMicros: offset,
      content: build?.call(id, now, offset),
    );
    _draftPending = true;
    if (_draftTimer?.isActive ?? false) return;
    _flushDraft();
    _draftTimer = Timer(draftInterval, _flushDraft);
  }

  /// Reports the last input now; also after a reconnect and when time is up.
  void _flushDraft() {
    final draft = _draft;
    if (isClosed || !_draftPending || draft == null || !state.isConnected) {
      return;
    }
    if (_localSend case final send?) {
      _draftPending = false;
      send(UpdateDraftEvent(draft));
      return;
    }
    // Hosts of older versions do not know drafts.
    if (state.answers == null) return;
    _draftPending = false;
    try {
      _client!.sendDraft(
        questionId: draft.questionId,
        roundStartedAt: draft.roundStartedAt,
        changedAtMicros: draft.clientTimestampMicros,
        content: draft.content,
      );
    } on StateError {
      _draftPending = true;
    }
  }

  /// Sends the own last answer again after a team mate replaced it.
  void resend(AnswerSubmission answer) => submit(
    (id, timestamp, offset) => AnswerSubmission.fromJson({
      ...answer.toJson(),
      'playerId': id,
      'clientTimestampMicros': timestamp,
      'clockOffsetMicros': offset,
      'hostTimestampMicros': timestamp - offset,
    }),
  );

  void submit(
    AnswerSubmission Function(String playerId, int timestamp, int offset)
    build, {
    String? optionId,
  }) {
    if (!state.mayAnswerPoker || !state.mayEditAnswer || timeIsUp) return;
    AnswerSubmission stamped(String id, int timestamp, int offset) {
      _pendingTimestamp = timestamp;
      return build(id, timestamp, offset);
    }

    _beginSubmission(optionId: optionId);
    if (_localSend case final send?) {
      send(SubmitAnswerEvent(stamped(state.playerId!, _localNow!(), 0)));
    } else {
      _deliverSubmission(() => _client!.submitAnswer(stamped));
    }
  }

  void _deliverSubmission(void Function() send) {
    try {
      send();
    } on StateError {
      emit(
        state.copyWith(
          submissionStatus: SubmissionStatus.uncertain,
          error: 'Confirmation missing. Your answer may not have arrived.',
        ),
      );
      unawaited(_client?.disconnect());
    }
  }

  void chooseMultiple(List<String> optionIds) {
    final question = state.question;
    if (question is! MultipleChoiceQuestion ||
        !question.allowMultipleAnswers ||
        optionIds.isEmpty) {
      return;
    }
    submit(
      (id, timestamp, offset) => MultipleChoiceAnswer(
        playerId: id,
        questionId: question.id,
        clientTimestampMicros: timestamp,
        clockOffsetMicros: offset,
        optionIds: List.unmodifiable(optionIds),
      ),
    );
  }

  void selectJeopardyCell(String questionId) {
    if (!state.isConnected ||
        !(state.game?.mayPickQuestion(state.playerId) ?? false) ||
        state.game?.jeopardy?.pendingPickQuestionId != null) {
      return;
    }
    if (_localSend case final send?) {
      send(SelectJeopardyCellEvent(questionId, playerId: state.playerId));
    } else {
      _client?.selectJeopardyCell(questionId);
    }
  }

  void placeDailyDoubleWager(String questionId, int wager) {
    if (!state.isConnected || state.game?.recoveryPaused == true) return;
    if (_localSend case final send?) {
      send(
        PlaceDailyDoubleWagerEvent(
          wager,
          playerId: state.playerId,
          questionId: questionId,
        ),
      );
    } else {
      _client?.placeDailyDoubleWager(questionId, wager);
    }
  }

  /// Presses in the reaction game of the lobby (#174).
  void pressWarmup() {
    final age = _touchAgeMicros();
    final id = state.playerId;
    final warmup = state.game?.warmup;
    if (!state.isConnected ||
        id == null ||
        warmup == null ||
        warmup.hasPressed(id)) {
      return;
    }
    if (_localSend case final send?) {
      send(
        WarmupPressEvent(playerId: id, hostTimestampMicros: _localNow!() - age),
      );
    } else {
      _client?.pressWarmup(ageMicros: age);
    }
  }

  /// Gives a played question a thumb after the quiz (#173), `null` takes it
  /// back.
  void rateQuestion(String questionId, bool? up) {
    final id = state.playerId;
    if (!state.isConnected || id == null || state.game?.isFinished != true) {
      return;
    }
    if (_localSend case final send?) {
      send(RateQuestionEvent(playerId: id, questionId: questionId, up: up));
    } else {
      _client?.rateQuestion(questionId, up: up);
    }
  }

  /// Plays [jokerId] for the own team (aimed at [targetTeamId]).
  /// The entry this device voted for in the current gallery (#101).
  String? votedEntryId;

  /// Votes for a gallery entry of a creative task.
  void vote(String entryId) {
    final id = state.playerId;
    if (!state.isConnected ||
        id == null ||
        !(state.game?.round.voting ?? false)) {
      return;
    }
    votedEntryId = entryId;
    if (_localSend case final send?) {
      send(CastVoteEvent(playerId: id, entryId: entryId));
    } else {
      _client?.vote(entryId);
    }
    emit(state.copyWith(socialRefusal: null));
  }

  /// A Meme-Party action of this player (#116): reroll, caption, rating or
  /// the sets this device holds.
  void meme(MemeAction action) {
    final id = state.playerId;
    if (!state.isConnected || id == null || state.game?.meme == null) return;
    if (_localSend case final send?) {
      send(memeEventOf(id, action));
    } else {
      _client?.sendMeme(action);
    }
  }

  /// Hands in a creative task (#101): a picture is uploaded in pieces first,
  /// then the answer references it; text goes as it is.
  Future<void> submitCreative({
    required String questionId,
    Uint8List? bytes,
    String mimeType = 'image/png',
    String text = '',
  }) async {
    final id = state.playerId;
    if (id == null) return;
    String? assetId;
    if (bytes != null) {
      if (_localSend case final send?) {
        send(
          StoreCreativeUploadEvent(
            playerId: id,
            bytes: bytes,
            mimeType: mimeType,
          ),
        );
        assetId = sha256.convert(bytes).toString();
      } else {
        assetId = await _client?.uploadPicture(bytes, mimeType);
      }
      if (assetId == null) {
        throw StateError('Das Bild wurde nicht angenommen (zu groß?).');
      }
    }
    submit(
      (playerId, timestamp, offset) => CreativeAnswer(
        playerId: playerId,
        questionId: questionId,
        clientTimestampMicros: timestamp,
        clockOffsetMicros: offset,
        assetId: assetId,
        text: bytes == null ? text : '',
      ),
    );
  }

  /// Sends a live reaction (#106).
  void react(Reaction reaction) {
    final id = state.playerId;
    if (!state.isConnected ||
        id == null ||
        !(state.game?.reactionsOpen ?? false)) {
      return;
    }
    emit(state.copyWith(socialRefusal: null));
    if (_localSend case final send?) {
      send(ReactEvent(playerId: id, reaction: reaction));
    } else {
      _client?.react(reaction);
    }
  }

  /// Writes in the chat (#112) while it is open, or [toTeam] only to the
  /// own team (#189).
  void postChat(String text, {bool toTeam = false}) {
    final id = state.playerId;
    final open = toTeam
        ? state.game?.teamChatOf(id) != null
        : state.game?.chatOpen ?? false;
    if (!state.isConnected ||
        id == null ||
        !open ||
        cleanChatText(text).isEmpty) {
      return;
    }
    emit(state.copyWith(socialRefusal: null));
    if (_localSend case final send?) {
      send(PostChatEvent(playerId: id, text: text, toTeam: toTeam));
    } else if (toTeam) {
      _client?.postTeamChat(text);
    } else {
      _client?.postChat(text);
    }
  }

  void useJoker(String jokerId, {String? targetTeamId}) {
    final started = state.game?.round.startedAtHostMicros;
    if (!state.isConnected ||
        state.game?.recoveryPaused == true ||
        started == null ||
        state.game?.jokers == null) {
      return;
    }
    if (_localSend case final send?) {
      send(
        UseJokerEvent(
          jokerId: jokerId,
          playerId: state.playerId,
          targetTeamId: targetTeamId,
          roundStartedAt: started,
        ),
      );
    } else {
      _client?.useJoker(
        roundStartedAt: started,
        jokerId: jokerId,
        targetTeamId: targetTeamId,
      );
    }
  }

  void placePokerWager(int wager) {
    // While the teams bet on a category the question is still hidden; the
    // start of the round identifies it then.
    final questionId = state.question?.id;
    final startedAt = state.game?.round.startedAtHostMicros;
    if (!state.isConnected ||
        state.game?.recoveryPaused == true ||
        (questionId == null && startedAt == null) ||
        !(state.game?.poker?.acceptsStakes ?? false)) {
      return;
    }
    if (_localSend case final send?) {
      send(
        PlacePokerWagerEvent(
          playerId: state.playerId!,
          questionId: questionId,
          roundStartedAt: startedAt,
          wager: wager,
        ),
      );
    } else {
      _client?.placePokerWager(
        questionId: questionId,
        roundStartedAt: startedAt,
        wager: wager,
      );
    }
  }

  /// Leaves the session.
  Future<void> disconnect() async {
    _intentionalDisconnect = true;
    _saved = null;
    if (_localSend == null) await _store.clear();
    if (_baseUri case final room?) await RoomKeys.forget(room);
    await _teardown();
    if (isClosed) return;
    emit(const PlayerSessionState());
  }

  @override
  Future<void> close() async {
    _intentionalDisconnect = true;
    // The player went to the main menu: the app starts there, too.
    if (_saved?.use == SavedSessionUse.playing) {
      unawaited(_useSavedAs(SavedSessionUse.menu));
    }
    _attemptLimit?.cancel();
    _avatarSettings.changes.removeListener(_avatarChanged);
    await _teardown();
    MediaPreloadSettings.instance.enabled.removeListener(
      _preloadSettingChanged,
    );
    MediaPreloadSettings.instance.maxMegabytes.removeListener(
      _preloadSettingChanged,
    );
    _preloadLink.dispose();
    preloader.dispose();
    await _reactions.close();
    return super.close();
  }

  void _onSnapshot(GameState game, {bool? accepted, PlayerAnswers? answers}) {
    if (isClosed) return;
    final questionId = game.round.question?.id;
    final isNewRound =
        questionId != _lastQuestionId ||
        game.round.startedAtHostMicros != _lastRoundStart;
    _lastRoundStart = game.round.startedAtHostMicros;
    _lastQuestionId = questionId;

    final client = _client;
    final id = client?.playerId ?? state.playerId;

    // The buzzer reopens after a wrong steal, so the local "already buzzed"
    // guard has to follow the authoritative queue instead of latching forever.
    final stillQueued =
        id != null &&
        game.round.buzzerQueue.any((press) => press.playerId == id);
    final hasBuzzed = stillQueued;
    if (isNewRound) {
      _pendingTimestamp = null;
      _draft = null;
      _draftPending = false;
    }
    final answer = answers?.own ?? game.round.answers[id];
    final pendingTimestamp = _pendingTimestamp;
    final confirmed = answers != null && answer != null
        // A replacement is confirmed by itself, not by the answer before it.
        ? pendingTimestamp == null ||
              answer.clientTimestampMicros >= pendingTimestamp
        : accepted ?? (id != null && game.round.hasSubmitted(id));
    final receiptKnown =
        accepted != null ||
        answers != null ||
        _localSend != null ||
        game.round.status == RoundStatus.revealed;
    final restored = _restoringSnapshot;
    _restoringSnapshot = false;
    final pending =
        !isNewRound &&
        (state.submissionStatus == SubmissionStatus.sending ||
            state.submissionStatus == SubmissionStatus.uncertain);
    final keepPending = pending && !confirmed && (!restored || !receiptKnown);
    if (!keepPending) _submissionTimer?.cancel();

    final baseline = isNewRound ? state.copyWith(clearSubmission: true) : state;
    emit(
      baseline.copyWith(
        game: game,
        playerId: id,
        // Changes when the lobby moves on to the next quiz.
        serverName: client?.serverName,
        clockOffsetMicros: client?.clock.clockOffsetMicros,
        roundTripMicros: client?.clock.roundTripMicros,
        answers: answers,
        clearSubmission: !confirmed && !keepPending,
        lastSubmittedOptionId: answer is MultipleChoiceAnswer
            ? (answer.optionIds == null ? answer.optionId : 'submitted')
            : confirmed
            ? 'submitted'
            : null,
        hasBuzzed: hasBuzzed || (keepPending && state.hasBuzzed),
        submissionStatus: confirmed
            ? SubmissionStatus.accepted
            : keepPending
            ? state.submissionStatus
            : pending
            ? SubmissionStatus.rejected
            : !isNewRound && state.submissionStatus == SubmissionStatus.rejected
            ? SubmissionStatus.rejected
            : SubmissionStatus.idle,
      ),
    );
    // After a reconnect, and when the answers were just closed.
    if (restored || !game.round.status.acceptsInput) _flushDraft();
  }

  Future<void> _teardown() async {
    _submissionTimer?.cancel();
    _draftTimer?.cancel();
    _restoringSnapshot = true;
    _retryTimer?.cancel();
    _retryTimer = null;
    await _gameSubscription?.cancel();
    await _snapshotSubscription?.cancel();
    await _clockSubscription?.cancel();
    await _statusSubscription?.cancel();
    await _errorSubscription?.cancel();
    await _lobbySubscription?.cancel();
    await _admissionSubscription?.cancel();
    await _queueSubscription?.cancel();
    _queueSubscription = null;
    await _deviceCheckSubscription?.cancel();
    await _logSubscription?.cancel();
    await _teamDraftsSubscription?.cancel();
    await _chatSubscription?.cancel();
    await _teamChatSubscription?.cancel();
    await _socialSubscription?.cancel();
    await _reactionSubscription?.cancel();
    await _localDraftSubscription?.cancel();
    _gameSubscription = null;
    _snapshotSubscription = null;
    _statusSubscription = null;
    _errorSubscription = null;
    _lobbySubscription = null;
    _admissionSubscription = null;
    _deviceCheckSubscription = null;
    _logSubscription = null;
    _teamDraftsSubscription = null;
    _chatSubscription = null;
    _teamChatSubscription = null;
    _socialSubscription = null;
    _reactionSubscription = null;
    _localDraftSubscription = null;
    _lastQuestionId = null;
    await _client?.dispose();
    _client = null;
  }
}
