/// The quizmaster dashboard.
///
/// Owns the [QuizEngineBloc] — the single source of truth of a session — and
/// the [HostServerCubit] that publishes it over the network.
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../memes/meme_look.dart';
import '../memes/meme_host.dart';
import '../memes/meme_library_access.dart';
import '../memes/meme_library_ui.dart';

import '../l10n/app_localizations.dart';
import '../settings/settings_page.dart';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/engine/guest_wifi_cubit.dart';
import '../../core/engine/quiz_engine_bloc.dart';
import '../../core/data/session_checkpoint.dart';
import '../../core/data/session_recovery.dart';
import '../../core/models/models.dart';
import '../common/adaptive_layout.dart';
import '../common/bundled_web_client.dart';
import '../common/session_notifications.dart';
import '../common/quizmo_theme.dart';
import '../player/player_page.dart';
import '../spectator/tv_page.dart';
import 'dashboard_panels.dart';
import 'game_sections.dart';
import 'host_server_cubit.dart';
import 'recovery/recovery_store.dart';
import 'recovery/rebind_recovery_panel.dart';
import '../../core/engine/session_access.dart';
import 'session_access_panel.dart';
import 'tech_check_page.dart' deferred as tech_check;
import 'layout/dashboard_layout.dart';
import 'layout/dashboard_section_view.dart';
import 'cohost_access_panel.dart';
import 'home_assistant_bridge.dart';
import 'pool/question_stats_recorder.dart';
import 'wifi/guest_wifi_toggle.dart';

/// Host facing screen: run the server, drive rounds, judge answers.
class HostDashboardPage extends StatelessWidget {
  /// Creates the dashboard for [quiz].
  const HostDashboardPage({
    required this.quiz,
    this.checkpoint,
    this.recoveryStore,
    super.key,
  });

  /// Quiz definition fixed for this hosted session.
  final Quiz quiz;
  final SessionCheckpoint? checkpoint;
  final SessionRecoveryStore? recoveryStore;

  @override
  Widget build(BuildContext context) {
    return MultiBlocProvider(
      providers: [
        BlocProvider<QuizEngineBloc>(
          create: (_) => QuizEngineBloc(
            restoredGame: checkpoint?.pausedGame(),
            recoverySessionId: checkpoint?.sessionId ?? newRecoveryId(),
            resumeTokenHashes: checkpoint?.resumeTokenHashes ?? const {},
            accessState: checkpoint?.accessState ?? const SessionAccessState(),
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
          ),
        ),
        BlocProvider<GuestWifiCubit>(create: (_) => GuestWifiCubit()),
        BlocProvider<HostServerCubit>(
          create: (context) => HostServerCubit(
            engine: context.read<QuizEngineBloc>(),
            guestWifi: context.read<GuestWifiCubit>(),
            serverName: quiz.name,
            // Lets guests load the player client straight from this device, so
            // the LAN address is all they need.
            webClient: bundledWebClient(),
            // Flags a stale packed player, which TV screens would load.
            appVersion: hostAppVersion,
          ),
        ),
      ],
      child: _RecoveryOwner(
        quiz: quiz,
        checkpoint: checkpoint,
        store: recoveryStore,
      ),
    );
  }
}

class _RecoveryOwner extends StatefulWidget {
  const _RecoveryOwner({required this.quiz, this.checkpoint, this.store});
  final Quiz quiz;
  final SessionCheckpoint? checkpoint;
  final SessionRecoveryStore? store;
  @override
  State<_RecoveryOwner> createState() => _RecoveryOwnerState();
}

class _RecoveryOwnerState extends State<_RecoveryOwner>
    with WidgetsBindingObserver {
  SessionRecovery? _recovery;
  StreamSubscription<RecoveryException>? _errors;
  Timer? _ticker;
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
      final store = widget.store ?? await createRecoveryStore();
      if (!mounted) return;
      final recovery = SessionRecovery(
        engine: context.read<QuizEngineBloc>(),
        quiz: widget.quiz,
        store: store,
        restored: widget.checkpoint,
        previousJoinUri: widget.checkpoint?.previousJoinUri,
      );
      _recovery = recovery;
      _errors = recovery.errors.listen((_) {
        if (mounted) setState(() {});
      });
      await recovery.start();
      if (!mounted) {
        await recovery.close();
        return;
      }
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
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

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    unawaited(_errors?.cancel());
    unawaited(_recovery?.close());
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
        try {
          await context.read<HostServerCubit>().stop();
          await _recovery!.checkpoint();
          await _recovery!.close();
          if (!mounted) return;
          setState(() {
            _canLeave = true;
          });
          await WidgetsBinding.instance.endOfFrame;
          if (context.mounted) Navigator.of(context).pop();
        } on RecoveryException {
          _leaving = false;
          if (mounted) setState(() {});
        }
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
            child: _HostDashboardView(
              quiz: widget.quiz,
              quizName: widget.quiz.name,
              recovery: _recovery!,
              previousJoinUri: widget.checkpoint?.previousJoinUri,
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
    this.previousJoinUri,
  });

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
                    },
                    leading: [
                      if (serverState.outdatedWebClientVersion
                          case final version?)
                        OutdatedWebClientBanner(webClientVersion: version),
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
                      if (!kIsWeb)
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
    final failed = recovery.lastError != null;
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
                child: Text(
                  !failed
                      ? context.tr('Automatic recovery save: {0}', [
                          recovery.lastSavedAtMicros == null
                              ? '-'
                              : DateTime.fromMicrosecondsSinceEpoch(
                                  recovery.lastSavedAtMicros!,
                                ).toLocal().toString(),
                        ])
                      : context.tr(recovery.lastError!.message),
                  style: TextStyle(
                    color: failed ? scheme.error : null,
                    fontFeatures: const [FontFeature.tabularFigures()],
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
