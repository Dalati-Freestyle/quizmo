/// The quizmaster dashboard.
///
/// Owns the [QuizEngineBloc] — the single source of truth of a session — and
/// the [HostServerCubit] that publishes it over the network.
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import '../memes/meme_look.dart';
import '../memes/meme_host.dart';
import '../memes/meme_library_access.dart';
import '../memes/meme_library_ui.dart';

import '../diagnostics/device_diagnostics_tile.dart';
import '../diagnostics/host_log_store.dart';
import '../l10n/app_localizations.dart';
import '../settings/experimental_settings.dart';
import '../settings/room_limit_settings.dart';
import '../settings/settings_page.dart';
import '../settings/internet_host/internet_host_store.dart';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/engine/guest_wifi_cubit.dart';
import '../../core/engine/quiz_engine_bloc.dart';
import '../../core/data/session_checkpoint.dart';
import '../../core/data/session_recovery.dart';
import '../../core/models/models.dart';
import '../../core/sync/clock.dart';
import '../common/adaptive_layout.dart';
import '../common/bundled_web_client.dart';
import '../common/game_sounds.dart';
import '../common/lobby_totals_view.dart';
import '../common/saved_at.dart';
import '../common/session_notifications.dart';
import '../common/quizmo_theme.dart';
import '../player/player_page.dart';
import '../spectator/tv_page.dart';
import '../memes/meme_server_access.dart';
import '../memes/meme_set_sync.dart';
import 'dashboard_panels.dart';
import 'game_sections.dart';
import 'host_server_cubit.dart';
import 'recovery/recovery_store.dart';
import 'recovery/rebind_recovery_panel.dart';
import '../../core/engine/session_access.dart';
import '../settings/buzzer_timing_store.dart';
import 'session_access_panel.dart';
import 'tech_check_page.dart' deferred as tech_check;
import 'editor/quiz_library_page.dart' deferred as quiz_library;
import 'layout/dashboard_layout.dart';
import 'layout/dashboard_section_view.dart';
import 'cohost_access_panel.dart';
import 'home_assistant_bridge.dart';
import 'pool/question_stats_recorder.dart';
import 'wifi/guest_wifi_toggle.dart';

/// Host facing screen: run the server, drive rounds, judge answers.
/// The engine of a hosted [quiz]: restored from [checkpoint], or fresh; with
/// [lobby] it continues the lobby of the game before (#141, #143) and keeps
/// its [recoverySessionId] and [accessState].
QuizEngineBloc hostEngineFor(
  Quiz quiz, {
  SessionCheckpoint? checkpoint,
  LobbyCarry? lobby,
  String? recoverySessionId,
  SessionAccessState? accessState,
}) {
  // Goes on after the last saved moment, whatever the clock says now.
  if (checkpoint != null) steadyAtLeast(checkpoint.game.hostTimeMicros);
  // The waits of this device (#236), for every way to host.
  final timing = BuzzerTimingStore.instance.timing.value;
  return QuizEngineBloc(
    restoredGame: checkpoint?.pausedGame(),
    recoverySessionId:
        checkpoint?.sessionId ?? recoverySessionId ?? newRecoveryId(),
    resumeTokenHashes: checkpoint?.resumeTokenHashes ?? const {},
    accessState:
        checkpoint?.accessState ?? accessState ?? const SessionAccessState(),
    lobby: checkpoint == null ? lobby : null,
    questionBank: quiz.questions,
    design: quiz.design,
    // The templates of a Meme-Party come from this device's library
    // (prepared before hosting, #116).
    meme: memeStateFor(
      quiz,
      MemeLibraryAccess.instance.library.value ?? const MemeLibrary(),
    ),
    autoContinueBuzzer: false,
    answerCountdown: QuizEngineBloc.defaultAnswerCountdown,
    draftGrace: QuizEngineBloc.defaultDraftGrace,
    buzzerGraceWindow: timing[BuzzerWait.grace],
    expiryGrace: timing[BuzzerWait.expiry],
    buzzerLead: timing[BuzzerWait.lead],
    buzzerReadyTimeout: timing[BuzzerWait.ready],
    duelWithin: QuizEngineBloc.defaultDuelWithin,
    teams: quiz.teamsById,
    mode: quiz.teams.isEmpty ? const SoloMode() : const TeamMode(),
    revealMode: switch (quiz.format) {
      StandardFormat(:final revealMode) => revealMode,
      JeopardyFormat() ||
      PokerFormat() ||
      SnowflakeFormat() ||
      KnockoutFormat() ||
      MemeFormat() => SolutionRevealMode.afterEachQuestion,
    },
    pokerStartingChips: switch (quiz.format) {
      PokerFormat(:final startingChips) => startingChips,
      StandardFormat() ||
      JeopardyFormat() ||
      SnowflakeFormat() ||
      KnockoutFormat() ||
      MemeFormat() => null,
    },
    pokerMinStake: switch (quiz.format) {
      PokerFormat(:final minStake) => minStake,
      StandardFormat() ||
      JeopardyFormat() ||
      SnowflakeFormat() ||
      KnockoutFormat() ||
      MemeFormat() => 0,
    },
    wrongPenalty: quiz.format.wrongPenalty,
    jokers: quiz.jokers,
    slides: quiz.slides,
    pokerMaxStake: switch (quiz.format) {
      PokerFormat(:final maxStake) => maxStake,
      StandardFormat() ||
      JeopardyFormat() ||
      SnowflakeFormat() ||
      KnockoutFormat() ||
      MemeFormat() => null,
    },
    jeopardyBoard: switch (quiz.format) {
      JeopardyFormat(:final board) => board,
      StandardFormat() ||
      PokerFormat() ||
      SnowflakeFormat() ||
      KnockoutFormat() ||
      MemeFormat() => null,
    },
    snowflakeScoring: switch (quiz.format) {
      SnowflakeFormat(:final scoring) => scoring,
      StandardFormat() ||
      JeopardyFormat() ||
      PokerFormat() ||
      KnockoutFormat() ||
      MemeFormat() => null,
    },
    knockoutLives: switch (quiz.format) {
      KnockoutFormat(:final lives) => lives,
      StandardFormat() ||
      JeopardyFormat() ||
      PokerFormat() ||
      SnowflakeFormat() ||
      MemeFormat() => null,
    },
  );
}

class HostDashboardPage extends StatefulWidget {
  /// Creates the dashboard for [quiz].
  const HostDashboardPage({
    required this.quiz,
    this.checkpoint,
    this.recoveryStore,
    super.key,
  });

  /// The quiz the session starts with; the lobby may move on to others
  /// (#141, #143).
  final Quiz quiz;
  final SessionCheckpoint? checkpoint;
  final SessionRecoveryStore? recoveryStore;

  @override
  State<HostDashboardPage> createState() => HostDashboardPageState();
}

/// Owns the engine of the quiz on stage, the guest Wi-Fi and the server.
/// The next quiz of the lobby gets a new engine; server, address and
/// connections stay ([HostServerCubit.replaceEngine]).
class HostDashboardPageState extends State<HostDashboardPage> {
  late Quiz _quiz = widget.quiz;
  late QuizEngineBloc _engine = hostEngineFor(
    widget.quiz,
    checkpoint: widget.checkpoint,
  );
  @override
  void initState() {
    super.initState();
    MemeSetSync.instance.paused = true;
    _journal = HostLogJournal(
      _server.diagnostics,
      session: _engine.recoverySessionId!,
      continued: widget.checkpoint != null,
      playerNames: {
        for (final player in _engine.state.game.players.values)
          if (widget.checkpoint != null) player.id: player.name,
      },
    );
    // A recovered party goes on with the sets of its server (#228).
    if (_engine.state.game.meme case final meme? when meme.usesServerSets) {
      MemeServerAccess.instance.remember(meme.templates.keys);
    }
    _collectLogs.value.addListener(_applyCollectLogs);
    unawaited(_collectLogs.load().then((_) => _applyCollectLogs()));
  }

  /// The stored switch; also changed in the settings while the lobby is open.
  final _collectLogs = CollectDiagnosticsSettings.instance;

  void _applyCollectLogs() {
    if (mounted) _server.diagnostics.enabled = _collectLogs.value.value;
  }

  /// Saves the technical log of this host next to the game (#227).
  late final HostLogJournal _journal;

  late final GuestWifiCubit _guestWifi = GuestWifiCubit();
  late final HostServerCubit _server = HostServerCubit(
    engine: _engine,
    guestWifi: _guestWifi,
    serverName: widget.quiz.name,
    // Lets guests load the player client straight from this device, so the
    // LAN address is all they need.
    webClient: bundledWebClient(),
    // Flags a stale packed player, which TV screens would load.
    appVersion: hostAppVersion,
    // The room size of this host device (#152).
    roomLimits: () => RoomLimitSettingsStore.instance.load(),
    // Players in the LAN who lack sets download them from here (#209).
    memeLibrary: () => MemeLibraryAccess.instance.load(),
    // The fixed sets of the own server, with their key on this device (#228).
    fixedMemeSets: () => MemeServerAccess.instance.ready(),
    // Experimental (#211): devices without the sets load single pictures.
    memeStreaming: () => MemeStreamingSettings.instance.load(),
    // Experimental (#228): rooms on a server are encrypted end to end.
    encryptRoom: () => EncryptedRoomSettings.instance.load(),
    // An app may open the room on an own server instead (#229).
    relayAccess: kIsWeb ? null : InternetHostStore.instance.relayAccess,
  );

  /// Whether the quiz on stage continues the lobby of an earlier one.
  bool _continuesLobby = false;

  /// Whether the template feedback of the party on stage went into the
  /// meme library already (once per engine, #140).
  bool _memeFeedbackSaved = false;

  /// Keeps what players said about the templates of the party on stage in
  /// the meme library, the one place the host reviews it (#140).
  void _saveMemeFeedback() {
    final meme = _engine.state.game.meme;
    if (_memeFeedbackSaved || meme == null) return;
    _memeFeedbackSaved = true;
    final feedback = memeFeedbackOf(meme, DateTime.now().toUtc());
    if (feedback.isEmpty) return;
    unawaited(
      MemeLibraryAccess.instance
          .update((library) => library.withFeedback(feedback))
          .then<void>((_) {}, onError: (Object _) {}),
    );
  }

  /// The finished game whose thumbs (#173) are not in the question pool yet.
  GameState? _rated;

  /// Counts the thumbs of the finished game; players may change them until
  /// the host moves on, so this waits until then.
  void _saveQuestionRatings() {
    final game = _rated;
    _rated = null;
    if (game == null || game.questionRatings.isEmpty) return;
    unawaited(recordQuestionRatings(_quiz, game));
  }

  /// Completes when the recovery of the quiz before has let go of the store;
  /// the recovery of the next quiz waits for it.
  Future<void> _previousRecovery = Future.value();

  /// The engine of the quiz on stage.
  @visibleForTesting
  QuizEngineBloc get engine => _engine;

  /// Moves the lobby on to [quiz] without the library page (tests).
  @visibleForTesting
  Future<void> startNextQuiz(Quiz quiz) => _startNextQuiz(quiz);

  /// Hands the lobby to [quiz]: a new engine with the players, teams,
  /// settings and the overall standing of the old one.
  Future<void> _startNextQuiz(Quiz quiz) async {
    _saveMemeFeedback();
    _saveQuestionRatings();
    final old = _engine;
    final next = hostEngineFor(
      quiz,
      lobby: LobbyCarry.after(
        old.state.game,
        quizName: _quiz.name,
        resumeTokenHashes: old.resumeTokenHashes,
      ),
      recoverySessionId: old.recoverySessionId,
      accessState: old.access.state,
    );
    await _server.replaceEngine(next, serverName: quiz.name);
    if (!mounted) {
      await next.close();
      return;
    }
    setState(() {
      _quiz = quiz;
      _engine = next;
      _continuesLobby = true;
      _memeFeedbackSaved = false;
    });
    // The old engine goes once no widget of the old quiz listens any more.
    old.autopilot.stop();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(old.close()));
  }

  @override
  void dispose() {
    MemeSetSync.instance.paused = false;
    _saveMemeFeedback();
    _saveQuestionRatings();
    _collectLogs.value.removeListener(_applyCollectLogs);
    // Like nested providers: the server first, the engine last, all at once.
    unawaited(_server.close());
    unawaited(_journal.close());
    unawaited(_guestWifi.close());
    unawaited(_engine.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      BlocListener<QuizEngineBloc, QuizEngineState>(
        bloc: _engine,
        listenWhen: (previous, current) =>
            previous.game.meme?.phase != MemePhase.finished &&
            current.game.meme?.phase == MemePhase.finished,
        listener: (context, state) => _saveMemeFeedback(),
        child: BlocListener<QuizEngineBloc, QuizEngineState>(
          bloc: _engine,
          listenWhen: (previous, current) =>
              previous.game.isFinished || current.game.isFinished,
          listener: (context, state) {
            if (state.game.isFinished) {
              _rated = state.game;
            } else {
              _saveQuestionRatings(); // played again in the same lobby
            }
          },
          child: _providers(),
        ),
      );

  Widget _providers() => MultiBlocProvider(
    providers: [
      BlocProvider<QuizEngineBloc>.value(value: _engine),
      BlocProvider<GuestWifiCubit>.value(value: _guestWifi),
      BlocProvider<HostServerCubit>.value(value: _server),
    ],
    child: _RecoveryOwner(
      // A new engine starts its own recovery.
      key: ObjectKey(_engine),
      quiz: _quiz,
      checkpoint: _continuesLobby ? null : widget.checkpoint,
      store: widget.recoveryStore,
      continuesLobby: _continuesLobby,
      waitFor: () => _previousRecovery,
      onRecoveryClosing: (closing) => _previousRecovery = closing,
      onNextQuiz: _startNextQuiz,
    ),
  );
}

class _RecoveryOwner extends StatefulWidget {
  const _RecoveryOwner({
    required this.quiz,
    required this.onNextQuiz,
    this.checkpoint,
    this.store,
    this.continuesLobby = false,
    this.waitFor,
    this.onRecoveryClosing,
    super.key,
  });
  final Quiz quiz;

  /// The recovery of the quiz before, still letting go of the store. Read
  /// after the frame: the old owner is disposed after the new one starts.
  final Future<void> Function()? waitFor;

  /// Told when this recovery closes, so the next one can wait for it.
  final ValueChanged<Future<void>>? onRecoveryClosing;
  final SessionCheckpoint? checkpoint;
  final SessionRecoveryStore? store;
  final bool continuesLobby;

  /// Moves the lobby on to another quiz (#141, #143).
  final Future<void> Function(Quiz quiz) onNextQuiz;
  @override
  State<_RecoveryOwner> createState() => _RecoveryOwnerState();
}

class _RecoveryOwnerState extends State<_RecoveryOwner>
    with WidgetsBindingObserver {
  SessionRecovery? _recovery;
  StreamSubscription<RecoveryException>? _errors;
  StreamSubscription<void>? _saves;

  /// Whether the page shows a failed save.
  bool _failing = false;
  String? _startupError;
  bool _ready = false;
  bool _leaving = false;
  bool _canLeave = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  Future<void> _start() async {
    try {
      // The old owner of the store is disposed in this very frame.
      await Future<void>.value();
      await widget.waitFor?.call();
      final store = widget.store ?? await createRecoveryStore();
      if (!mounted) return;
      final recovery = SessionRecovery(
        engine: context.read<QuizEngineBloc>(),
        quiz: widget.quiz,
        store: store,
        restored: widget.checkpoint,
        previousJoinUri: widget.checkpoint?.previousJoinUri,
        continuesLobby: widget.continuesLobby,
      );
      _recovery = recovery;
      _errors = recovery.errors.listen((_) {
        if (mounted) setState(() => _failing = true);
      });
      _saves = recovery.saves.listen((_) {
        // Saved again; the time of the save updates itself (#216).
        if (mounted && _failing) setState(() => _failing = false);
      });
      await recovery.start();
      if (!mounted) {
        await recovery.close();
        return;
      }
      setState(() {
        _ready = true;
      });
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          _startupError = '$error';
        });
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(
        context.read<HostServerCubit>().setDiscoverySuspended(
          state != AppLifecycleState.resumed,
        ),
      );
    }
    if (_ready && state != AppLifecycleState.resumed) {
      unawaited(_checkpoint());
    }
  }

  Future<void> _checkpoint() async {
    try {
      await _recovery?.checkpoint();
    } on RecoveryException {
      if (mounted) setState(() {});
    }
  }

  Future<bool> _leaveUnsaved(BuildContext context) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(context.tr('Spiel ohne Speichern verlassen?')),
          content: Text(
            context.tr(
              'Der Spielstand ließ sich nicht speichern. Wenn du gehst, lässt sich nur der letzte gespeicherte Stand fortsetzen.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.tr('Cancel')),
            ),
            FilledButton(
              key: const ValueKey('leave-unsaved'),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: () => Navigator.pop(context, true),
              child: Text(context.tr('Leave')),
            ),
          ],
        ),
      ) ??
      false;

  bool _switching = false;

  /// Saves and closes the recovery of the quiz on stage, then hands the
  /// lobby to [quiz]; the next quiz starts a recovery of its own.
  Future<void> _nextQuiz(Quiz quiz) async {
    if (_switching) return;
    _switching = true;
    try {
      await _recovery?.checkpoint();
    } on RecoveryException {
      // The error is shown; the next quiz replaces the save anyway.
    }
    await _recovery?.close();
    if (!mounted) return;
    await widget.onNextQuiz(quiz);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_errors?.cancel());
    unawaited(_saves?.cancel());
    final closing = _recovery?.close() ?? Future<void>.value();
    widget.onRecoveryClosing?.call(closing);
    unawaited(closing);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return Scaffold(
        appBar: AppBar(title: Text(context.tr('Saved game recovery'))),
        body: Center(
          child: _startupError == null
              ? const CircularProgressIndicator()
              : Padding(
                  padding: const EdgeInsets.all(QuizmoSpace.xl),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.error_outline,
                        size: 32,
                        color: Theme.of(context).colorScheme.error,
                      ),
                      const SizedBox(height: QuizmoSpace.md),
                      Text(
                        context.tr(_startupError!),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: QuizmoSpace.lg),
                      OutlinedButton(
                        onPressed: () async {
                          await _errors?.cancel();
                          await _saves?.cancel();
                          await _recovery?.close();
                          if (!mounted) return;
                          setState(() {
                            _startupError = null;
                          });
                          await _start();
                        },
                        child: Text(context.tr('Retry')),
                      ),
                    ],
                  ),
                ),
        ),
      );
    }
    return PopScope(
      canPop: _canLeave,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop || _leaving) return;
        _leaving = true;
        final game = context.read<QuizEngineBloc>().state.game;
        try {
          await context.read<HostServerCubit>().stop();
        } on Object {
          // The room is given up in any case.
        }
        try {
          if (widget.checkpoint == null &&
              !widget.continuesLobby &&
              !game.isStarted &&
              !game.isFinished &&
              game.round.question == null &&
              game.reportRounds.isEmpty &&
              game.players.isEmpty) {
            // Nobody joined and nothing was played: no game to resume.
            await _recovery!.discard();
          } else {
            await _recovery!.checkpoint();
            await _recovery!.close();
          }
        } on Object {
          // Never trapped on this page: without a save the host decides.
          if (!context.mounted) return;
          if (!await _leaveUnsaved(context)) {
            _leaving = false;
            if (mounted) setState(() {});
            return;
          }
          await _recovery!.close();
        }
        if (!mounted) return;
        setState(() {
          _canLeave = true;
        });
        await WidgetsBinding.instance.endOfFrame;
        if (context.mounted) Navigator.of(context).pop();
      },
      child: BlocListener<QuizEngineBloc, QuizEngineState>(
        // Every finished game feeds the question statistics (#104).
        listenWhen: (previous, current) =>
            !previous.game.isFinished && current.game.isFinished,
        listener: (context, state) =>
            unawaited(recordQuestionStats(widget.quiz, state.game)),
        child: BlocListener<HostServerCubit, HostServerState>(
          listenWhen: (previous, current) =>
              current.endpoint != null && previous.endpoint != current.endpoint,
          listener: (context, state) {
            _recovery!.previousJoinUri = state.endpoint!.lanUri;
            unawaited(_checkpoint());
          },
          // Events for the smart home (#111); only on the real host.
          child: HomeAssistantBridge(
            engine: context.read<QuizEngineBloc>(),
            child: HostSounds(
              engine: context.read<QuizEngineBloc>(),
              child: _HostDashboardView(
                quiz: widget.quiz,
                quizName: widget.quiz.name,
                recovery: _recovery!,
                previousJoinUri: widget.checkpoint?.previousJoinUri,
                onNextQuiz: _nextQuiz,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HostDashboardView extends StatelessWidget {
  const _HostDashboardView({
    required this.quiz,
    required this.quizName,
    required this.recovery,
    required this.onNextQuiz,
    this.previousJoinUri,
  });

  /// Moves the lobby on to another quiz (#141, #143).
  final Future<void> Function(Quiz quiz) onNextQuiz;

  final Quiz quiz;
  final String quizName;
  final SessionRecovery recovery;
  final Uri? previousJoinUri;

  @override
  Widget build(BuildContext context) {
    final engine = context.read<QuizEngineBloc>();

    return JeopardyPickConfirmation(
      engine: engine,
      child: BlocBuilder<QuizEngineBloc, QuizEngineState>(
        builder: (context, engineState) {
          return BlocBuilder<HostServerCubit, HostServerState>(
            builder: (context, serverState) {
              final game = engineState.game;
              final savedRemainingMicros =
                  (game.round.question?.timeLimit.inMicroseconds ?? 0) -
                  game.round.timerElapsedAt(game.hostTimeMicros).inMicroseconds;

              // The preview connects through loopback (always reachable on
              // this device) but tells players the LAN address they can use.
              VoidCallback? openTvPreview;
              if (serverState.endpoint case final endpoint?) {
                openTvPreview = () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    fullscreenDialog: true,
                    builder: (_) => TvPage(
                      hostUri: endpoint.loopbackUri,
                      joinUri: endpoint.lanUri,
                    ),
                  ),
                );
              }

              final page = Scaffold(
                appBar: AppBar(
                  title: Text(context.tr("Quizmaster · {0}", [quizName])),
                  actions: [
                    IconButton(
                      tooltip: context.tr("Technikcheck"),
                      icon: const Icon(Icons.fact_check_outlined),
                      onPressed: () => openTechCheck(context, game),
                    ),
                    const SettingsButton(),
                    IconButton(
                      key: const ValueKey('next-quiz'),
                      tooltip: context.tr('Nächstes Quiz in dieser Lobby'),
                      icon: const Icon(Icons.playlist_play),
                      onPressed: () => _pickNextQuiz(context, game),
                    ),
                    IconButton(
                      tooltip: context.tr("Preview the TV screen"),
                      onPressed: openTvPreview,
                      icon: const Icon(Icons.tv),
                    ),
                    IconButton(
                      tooltip: context.tr(
                        "Join this session as a local player",
                      ),
                      onPressed: serverState.endpoint == null
                          ? null
                          : () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => PlayerPage(
                                  initialHostUri:
                                      serverState.endpoint!.loopbackUri,
                                ),
                              ),
                            ),
                      icon: const Icon(Icons.person_add_alt),
                    ),
                    IconButton(
                      tooltip: context.tr("Reset scores"),
                      onPressed: () => engine.add(const ResetGameEvent()),
                      icon: const Icon(Icons.restart_alt),
                    ),
                    GameModeMenu(engine: engine),
                  ],
                ),
                body: SessionNotifications(
                  game: game,
                  child: DashboardSectionGrid(
                    // The recovery status may be hidden; resuming a
                    // recovered game and a failing save still need it.
                    forceVisible: {
                      if (game.recoveryPaused || recovery.lastError != null)
                        DashboardSection.recovery,
                      // The players of a continued game wait for the server.
                      if (game.players.isNotEmpty &&
                          !game.isOver &&
                          (serverState.status != HostServerStatus.running ||
                              serverState.reconnecting))
                        DashboardSection.server,
                    },
                    leading: [
                      if (serverState.outdatedWebClientVersion
                          case final version?)
                        OutdatedWebClientBanner(webClientVersion: version),
                      // The quiz is over: the next one in the same lobby
                      // (#141, #143), with the overall standing.
                      if (game.isOver)
                        _NextQuizBanner(
                          game: game,
                          quizName: quizName,
                          onNextQuiz: () => _pickNextQuiz(context, game),
                        ),
                    ],
                    sections: {
                      DashboardSection.sessionAccess: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SessionAccessPanel(access: engine.access),
                          // Everything devices need to play along (#116).
                          if (game.meme case final meme?)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: OutlinedButton.icon(
                                key: const ValueKey('meme-host-export'),
                                onPressed: () => exportMemeSets(
                                  context,
                                  [
                                    for (final ref in meme.sets)
                                      MemeSet(
                                        id: ref.id,
                                        versionId: ref.versionId,
                                        name: ref.name,
                                      ),
                                  ],
                                  quiz: switch (quiz.format) {
                                    final MemeFormat format => quiz.copyWith(
                                      format: format.copyWith(sets: meme.sets),
                                    ),
                                    _ => quiz,
                                  },
                                ),
                                icon: const Icon(Icons.ios_share),
                                label: Text(
                                  context.tr(
                                    'Meme-Party mit Sets exportieren (ZIP)',
                                  ),
                                ),
                              ),
                            ),
                          // Remote controls are host-only (#98).
                          CoHostAccessPanel(
                            engine: engine,
                            joinUri: serverState.endpoint?.lanUri,
                          ),
                        ],
                      ),
                      // Guest Wi-Fi only exists for the embedded LAN host;
                      // the browser host plays through the internet relay.
                      if (!kIsWeb && serverState.endpoint?.publicUri == null)
                        DashboardSection.guestWifi: GuestWifiToggle(
                          guestWifi: context.read<GuestWifiCubit>(),
                        ),
                      DashboardSection.recovery: _RecoveryPanel(
                        recovery: recovery,
                        engine: engine,
                        game: game,
                        previousJoinUri: previousJoinUri,
                        savedRemainingMicros: savedRemainingMicros,
                      ),
                      ...buildGameSections(
                        context,
                        engine: engine,
                        engineState: engineState,
                        quizName: quizName,
                        connectionsAvailable:
                            serverState.status == HostServerStatus.running,
                        tvJoinUri: serverState.endpoint?.lanUri,
                        startLead: LobbyServerNotice(
                          state: serverState,
                          onStart: () =>
                              context.read<HostServerCubit>().start(),
                        ),
                        startExtras: [
                          OutlinedButton.icon(
                            key: const ValueKey("open-tech-check"),
                            onPressed: () => openTechCheck(context, game),
                            icon: const Icon(Icons.fact_check_outlined),
                            label: Text(context.tr("Technikcheck")),
                          ),
                        ],
                      ),
                      DashboardSection.server: ServerControlPanel(
                        state: serverState,
                        connectedPlayers:
                            serverState.status == HostServerStatus.running
                            ? game.connectedPlayers.length
                            : 0,
                        onOpenTvPreview: openTvPreview,
                        tvRoomCode: game.tvRoomCode,
                        onTvRoomCode: (shown) => context
                            .read<QuizEngineBloc>()
                            .add(SetTvRoomCodeEvent(shown)),
                        onStart: () => context.read<HostServerCubit>().start(),
                        onStop: () => context.read<HostServerCubit>().stop(),
                      ),
                      DashboardSection.serverLog: ServerLogPanel(
                        logs: serverState.logs,
                      ),
                    },
                  ),
                ),
              );
              // A Meme-Party has its own quiet look (#116).
              return switch (game.meme) {
                final meme? => MemeLook(style: meme.style, child: page),
                null => page,
              };
            },
          );
        },
      ),
    );
  }
}

extension on _HostDashboardView {
  /// Lets the host pick the next quiz for the same lobby (#141, #143).
  Future<void> _pickNextQuiz(BuildContext context, GameState game) async {
    if (game.isStarted && !game.isOver) {
      final go = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(context.tr('Quiz wechseln?')),
          content: Text(
            context.tr(
              'Das laufende Quiz endet sofort und zählt nicht für die Gesamtwertung. Spieler und Teams bleiben in der Lobby.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.tr('Abbrechen')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(context.tr('Wechseln')),
            ),
          ],
        ),
      );
      if (go != true || !context.mounted) return;
    }
    await quiz_library.loadLibrary();
    if (!context.mounted) return;
    final chosen = await Navigator.of(context).push<Quiz>(
      MaterialPageRoute<Quiz>(
        builder: (_) => quiz_library.QuizLibraryPage(selectForHosting: true),
      ),
    );
    if (chosen == null || !context.mounted) return;
    // A Meme-Party needs its sets on this device (#116).
    final quiz = await prepareMemeHosting(context, chosen);
    if (quiz == null || !context.mounted) return;
    await onNextQuiz(quiz);
  }
}

/// "Quiz beendet": the overall standing so far and the next quiz.
class _NextQuizBanner extends StatelessWidget {
  const _NextQuizBanner({
    required this.game,
    required this.quizName,
    required this.onNextQuiz,
  });

  final GameState game;
  final String quizName;
  final VoidCallback onNextQuiz;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      key: const ValueKey('next-quiz-banner'),
      child: Padding(
        padding: const EdgeInsets.all(QuizmoSpace.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              context.tr('„{0}“ ist beendet.', [quizName]),
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: QuizmoSpace.xs),
            Text(
              context.tr(
                'Starte das nächste Quiz in dieser Lobby: Adresse, QR-Code, Spieler und Teams bleiben, die Punkte beginnen bei 0.',
              ),
            ),
            const SizedBox(height: QuizmoSpace.md),
            LobbyTotalsView(
              game: game,
              totals: game.lobbyTotals.plus(game, quizName),
            ),
            const SizedBox(height: QuizmoSpace.md),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                key: const ValueKey('next-quiz-start'),
                onPressed: onNextQuiz,
                icon: const Icon(Icons.playlist_play),
                label: Text(context.tr('Nächstes Quiz wählen')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RecoveryPanel extends StatelessWidget {
  const _RecoveryPanel({
    required this.recovery,
    required this.engine,
    required this.game,
    required this.previousJoinUri,
    required this.savedRemainingMicros,
  });

  final SessionRecovery recovery;
  final QuizEngineBloc engine;
  final GameState game;
  final Uri? previousJoinUri;
  final int savedRemainingMicros;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = QuizmoColors.of(context);
    final failure = recovery.lastError;
    final failed = failure != null;
    Widget note(String text) => Padding(
      padding: const EdgeInsets.only(top: QuizmoSpace.xs),
      child: Text(
        text,
        style: theme.textTheme.bodySmall?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
      ),
    );
    return PanelCard(
      title: context.tr('Saved game recovery'),
      icon: Icons.save_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Saved or failing: icon, colour and text.
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                failed ? Icons.error_outline : Icons.cloud_done_outlined,
                size: 20,
                color: failed ? scheme.error : colors.success,
              ),
              const SizedBox(width: QuizmoSpace.sm),
              Expanded(
                // A running round saves every second: only this line follows.
                child: StreamBuilder<void>(
                  stream: recovery.saves,
                  builder: (context, _) => Text(
                    !failed
                        ? context.tr('Automatic recovery save: {0}', [
                            recovery.lastSavedAtMicros == null
                                ? '-'
                                : savedAtText(
                                    context,
                                    recovery.lastSavedAtMicros!,
                                  ),
                          ])
                        : context.tr(failure.message),
                    style: TextStyle(
                      color: failed ? scheme.error : null,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (failed) ...[
            const SizedBox(height: QuizmoSpace.sm),
            OutlinedButton.icon(
              onPressed: () async {
                try {
                  await recovery.checkpoint();
                } on RecoveryException {
                  // The persistent status above shows this failure.
                }
              },
              icon: const Icon(Icons.refresh),
              label: Text(context.tr('Retry')),
            ),
          ],
          if (previousJoinUri != null)
            note(
              context.tr('Previous invitation (may be invalid): {0}', [
                previousJoinUri,
              ]),
            ),
          if (game.recoveryPaused) ...[
            const SizedBox(height: QuizmoSpace.md),
            // The game stands still until the host decides: say so first.
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors.warningContainer,
                borderRadius: BorderRadius.circular(QuizmoRadius.md),
              ),
              child: Padding(
                padding: const EdgeInsets.all(QuizmoSpace.md),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.pause_circle_outline,
                      color: colors.onWarningContainer,
                    ),
                    const SizedBox(width: QuizmoSpace.sm),
                    Expanded(
                      child: Text(
                        context.tr(
                          'Game paused for recovery. Reconnect participants before continuing. Media stays paused.',
                        ),
                        style: TextStyle(
                          color: colors.onWarningContainer,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: QuizmoSpace.xs),
            if ((game.round.question?.hasTimeLimit ?? false) &&
                game.round.status.acceptsInput &&
                !(game.poker?.betting ?? false))
              Padding(
                padding: const EdgeInsets.only(top: QuizmoSpace.sm),
                child: Text(
                  context.tr('Saved timer: {0} s remaining', [
                    savedRemainingMicros <= 0
                        ? 0
                        : (savedRemainingMicros / 1000000).ceil(),
                  ]),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            note(
              context.tr(
                'Timer choices affect the current round only. Closed rounds stay closed.',
              ),
            ),
            if (previousJoinUri != null)
              note(
                context.tr(
                  'Internet recovery creates a new room. Old internet links are invalid; share the new invitation and TV links. LAN addresses may also change.',
                ),
              ),
            const SizedBox(height: QuizmoSpace.sm),
            RebindRecoveryPanel(engine: engine, game: game),
            for (final policy in RecoveryTimerPolicy.values)
              Padding(
                padding: const EdgeInsets.only(top: QuizmoSpace.sm),
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(44),
                  ),
                  onPressed: failed
                      ? null
                      : () => engine.add(ResumeRecoveredGameEvent(policy)),
                  child: Text(
                    context.tr(switch (policy) {
                      RecoveryTimerPolicy.savedTime =>
                        'Continue with saved time',
                      RecoveryTimerPolicy.restart => 'Restart the full timer',
                      RecoveryTimerPolicy.soft => 'Continue with a soft timer',
                    }),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// Unmissable warning that guests and TVs get an outdated web player.
///
/// A host started with `flutter run` (or built without re-running
/// `tool/bundle_web_client.dart`) embeds whatever `bundle.zip` is on disk, so
/// browsers then miss every newer feature although the host and its preview
/// already have it.
class OutdatedWebClientBanner extends StatelessWidget {
  /// Creates the banner.
  const OutdatedWebClientBanner({required this.webClientVersion, super.key});

  /// Version of the packed web player.
  final String webClientVersion;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      key: const ValueKey('outdated-web-client'),
      color: scheme.errorContainer,
      borderRadius: BorderRadius.circular(QuizmoRadius.md),
      child: Padding(
        padding: const EdgeInsets.all(QuizmoSpace.lg),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.error_outline, color: scheme.onErrorContainer),
            const SizedBox(width: QuizmoSpace.md),
            Expanded(
              child: Text(
                context.tr(
                  'Veralteter Web-Player ({0}): Spieler- und TV-Browser bekommen eine alte Version und sehen neue Funktionen nicht (z. B. Abschlussseite, Timer). Vor dem Start des Hosts „dart run tool/bundle_web_client.dart“ ausführen.',
                  [webClientVersion],
                ),
                style: TextStyle(color: scheme.onErrorContainer),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Opens the optional technical check (loaded on demand).
Future<void> openTechCheck(BuildContext context, GameState game) async {
  final engine = context.read<QuizEngineBloc>();
  final server = context.read<HostServerCubit>();
  final navigator = Navigator.of(context);
  await tech_check.loadLibrary();
  await navigator.push(
    MaterialPageRoute<void>(
      builder: (_) => tech_check.TechCheckPage(
        engine: engine,
        server: server,
        questions: game.questionBank,
      ),
    ),
  );
}
