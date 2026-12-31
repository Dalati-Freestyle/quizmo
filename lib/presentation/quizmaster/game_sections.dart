/// The game sections of the admin view, shared by the real host dashboard and
/// the quiz preview.
///
/// Both screens build their game controls only through [buildGameSections]
/// and [JeopardyPickConfirmation], so the preview always shows the same admin
/// elements as a hosted game. The dashboard adds the host-only sections
/// (server, session access, guest Wi-Fi, recovery, server log), the preview
/// adds its simulation controls.
library;

import '../memes/meme_host.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/engine/quiz_engine_bloc.dart';
import '../../core/models/models.dart';
import '../common/player_avatar.dart';
import '../common/media_timeline.dart';
import 'media_preload_status_view.dart';
import '../common/adaptive_layout.dart';
import '../common/joker_play_form.dart';
import '../common/host_clock.dart';
import '../common/joker_texts.dart';
import '../common/elimination_label.dart';
import '../common/knockout_texts.dart';
import '../common/scoreboard_view.dart';
import '../common/quizmo_theme.dart';
import '../common/warmup_view.dart';
import '../l10n/app_localizations.dart';
import 'correction_history_panel.dart';
import 'dashboard_panels.dart';
import 'layout/dashboard_layout.dart';
import 'session_report_panel.dart';
import 'social_host_controls.dart';
import 'team_admin.dart';
import 'admission_request_host.dart';
import 'autopilot_panel.dart';
import 'grading_dialog.dart';
import 'tv_preview_panel.dart';

/// Builds the game sections for [engineState] of [engine].
///
/// [startLead] stands above the start button (e.g. how players get in),
/// [startExtras] are added below the start button (e.g. the tech check on a
/// real host). [connectionsAvailable] tells the players panel whether online
/// states are meaningful.
Map<DashboardSection, Widget> buildGameSections(
  BuildContext context, {
  required QuizEngineBloc engine,
  required QuizEngineState engineState,
  required String quizName,
  bool connectionsAvailable = true,
  List<Widget> startExtras = const [],
  Widget? startLead,
  Uri? tvJoinUri,
  GuestWifi? guestWifi,
}) {
  // The host shows revealed pictures by its own clock (#100).
  int hostNow() => engine.hostNowMicros;
  return {
    for (final MapEntry(:key, :value) in _gameSections(
      context,
      engine: engine,
      engineState: engineState,
      quizName: quizName,
      connectionsAvailable: connectionsAvailable,
      startExtras: startExtras,
      startLead: startLead,
      tvJoinUri: tvJoinUri,
      guestWifi: guestWifi,
    ).entries)
      key: HostClock(
        nowMicros: hostNow,
        child: AvatarScope(
          players: engineState.game.players,
          bytesOf: engine.avatars.bytesOf,
          child: value,
        ),
      ),
  };
}

Map<DashboardSection, Widget> _gameSections(
  BuildContext context, {
  required QuizEngineBloc engine,
  required QuizEngineState engineState,
  required String quizName,
  required bool connectionsAvailable,
  required List<Widget> startExtras,
  required Widget? startLead,
  required Uri? tvJoinUri,
  required GuestWifi? guestWifi,
}) {
  final game = engineState.game;
  return {
    if (!game.isStarted)
      DashboardSection.startQuiz: PanelCard(
        title: context.tr("Quiz starten"),
        icon: Icons.play_circle_outline,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (startLead != null) ...[
              startLead,
              const SizedBox(height: QuizmoSpace.md),
            ],
            Text(
              context.tr(
                connectionsAvailable
                    ? "Spieler können beitreten. Die Fragenauswahl wird erst nach dem Start freigegeben."
                    : 'Die Fragenauswahl wird erst nach dem Start freigegeben.',
              ),
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: QuizmoSpace.md),
            // The one call to action of the lobby.
            FilledButton.icon(
              key: const ValueKey('start-quiz'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
                textStyle: const TextStyle(
                  fontFamily: QuizmoFonts.body,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              onPressed: () => engine.add(const StartGameEvent()),
              icon: const Icon(Icons.play_arrow),
              label: Text(context.tr("Quiz jetzt starten")),
            ),
            WarmupHostControls(game: game, engine: engine),
            // Whether the devices have the media before the first question.
            MediaPreloadStatusView(engine: engine),
            for (final extra in startExtras) ...[
              const SizedBox(height: QuizmoSpace.sm),
              extra,
            ],
          ],
        ),
      ),
    // A Meme-Party has rounds of memes instead of questions (#116).
    if (game.meme != null)
      DashboardSection.liveRound: MemeHostPanel(
        game: game,
        engine: engine,
        notice: engineState.notice,
      )
    else
      DashboardSection.liveRound: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MediaSeekReporter(
            onSeek: (mediaKey, position) => engine.add(
              SeekTvMediaEvent(mediaKey: mediaKey, position: position),
            ),
            child: LiveRoundPanel(
              state: engineState,
              onJudge: (wasCorrect) => engine.add(
                JudgeBuzzerEvent(
                  wasCorrect: wasCorrect,
                  playerId: game.round.activePlayerId,
                  questionId: game.round.question?.id,
                  startedAtHostMicros: game.round.startedAtHostMicros,
                  resolvedAttempts: game.round.resolvedAttempts,
                ),
              ),
              onJudgeBuzzer: engine.add,
              onShowHint: engine.add,
              onTakeBackHint: engine.add,
              onShowRevealMedia: engine.add,
              onSetVerbalAnswers: (enabled) =>
                  engine.add(SetVerbalAnswersEvent(enabled)),
              onSetCategorySlides: (enabled) =>
                  engine.add(SetCategorySlidesEvent(enabled)),
              onReveal: () => engine.add(const RevealRoundEvent()),
              onLock: () => engine.add(const LockBuzzerEvent()),
              onReopenBuzzer: () => engine.add(const ReopenBuzzerEvent()),
              onReopenBuzzerForAll: () =>
                  engine.add(const ReopenBuzzerEvent(forAll: true)),
              onEndRound: () => engine.add(const EndRoundEvent()),
              onSkipCountdown: () =>
                  engine.add(const EndAnswerCountdownEvent()),
              hostNowMicros: () => engine.hostNowMicros,
              stakesAction: _stakesAction(context, engine, game),
              onNext: () {
                if (game.isStarted) engine.add(const NextQuestionEvent());
              },
              onCloseRound: () => engine.add(const CloseRoundEvent()),
              onFinish: () => engine.add(const FinishQuizEvent()),
              onFinishEarly: () =>
                  engine.add(const FinishQuizEvent(early: true)),
            ),
          ),
          // Plays the quiz on its own (#103).
          if (game.isStarted) AutopilotPanel(engine: engine),
        ],
      ),
    if ([
      if (game.showsSlide) ...game.activeSlide!.media,
      if (game.round.question case final question?) ...[
        if (!game.showsSlide) ...question.media,
        if (game.round.status == RoundStatus.revealed && !game.showsSlide)
          ...question.solutionMedia
        else if (!game.showsSlide)
          for (final hint in game.round.shownHints) ...hint.media,
      ],
    ].any((m) => m is AudioAttachment || m is VideoAttachment))
      DashboardSection.media: PanelCard(
        title: context.tr("Medienwiedergabe"),
        icon: Icons.live_tv,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _BlockedTvNotice(screens: engine.mediaScreens),
            Wrap(
              spacing: QuizmoSpace.sm,
              runSpacing: QuizmoSpace.sm,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                  onPressed: () =>
                      engine.add(const ControlTvMediaEvent(TvMediaAction.play)),
                  icon: const Icon(Icons.play_arrow),
                  label: Text(context.tr("Abspielen")),
                ),
                OutlinedButton.icon(
                  onPressed: () => engine.add(
                    const ControlTvMediaEvent(TvMediaAction.pause),
                  ),
                  icon: const Icon(Icons.pause),
                  label: Text(context.tr("Pause")),
                ),
                OutlinedButton.icon(
                  onPressed: () => engine.add(
                    const ControlTvMediaEvent(TvMediaAction.restart),
                  ),
                  icon: const Icon(Icons.replay),
                  label: Text(context.tr("Neu starten")),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      game.tvMediaPaused
                          ? Icons.pause_circle_outline
                          : Icons.tv,
                      size: 18,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: QuizmoSpace.sm),
                    Flexible(
                      child: Text(
                        game.tvMediaPaused
                            ? context.tr('Überall pausiert')
                            : context.tr(
                                'TV spielt, andere Geräte nur auf Wunsch.',
                              ),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    DashboardSection.tvPreview: TvPreviewPanel(
      game: game,
      quizName: quizName,
      joinUri: tvJoinUri,
      guestWifi: guestWifi,
    ),
    if (game.poker case final poker?)
      DashboardSection.poker: PanelCard(
        title: context.tr("Pokerchips"),
        icon: Icons.casino_outlined,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              context.tr("{0} Startchips pro Team · {1}", [
                poker.startingChips,
                poker.betting
                    ? context.tr("Einsatzphase")
                    : context.tr("Antwortphase"),
              ]),
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: QuizmoSpace.lg),
            // Who sees the stakes of the other teams (#81).
            DropdownButtonFormField<StakeVisibility>(
              key: const ValueKey('stake-visibility'),
              initialValue: poker.stakeVisibility,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: context.tr("Einsätze sichtbar für"),
              ),
              items: [
                for (final visibility in StakeVisibility.values)
                  DropdownMenuItem(
                    value: visibility,
                    child: Text(
                      context.tr(switch (visibility) {
                        StakeVisibility.hostOnly =>
                          "Nur Spielleiter (bis zum Aufdecken)",
                        StakeVisibility.afterClose =>
                          "Alle, sobald die Einsätze geschlossen sind",
                        StakeVisibility.always => "Alle, sofort",
                      }),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (value) {
                if (value != null) engine.add(SetStakeVisibilityEvent(value));
              },
            ),
            if (game.round.question != null &&
                game.round.status != RoundStatus.revealed &&
                !poker.stakesPublic(resolved: false) &&
                poker.wagers.isNotEmpty)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  key: const ValueKey('reveal-stakes'),
                  onPressed: () => engine.add(const RevealStakesEvent()),
                  icon: const Icon(Icons.visibility_outlined),
                  label: Text(context.tr("Einsätze aufdecken")),
                ),
              ),
            const SizedBox(height: QuizmoSpace.sm),
            if (poker.minStake > 0 || poker.maxStake != null)
              Text(
                context.tr("Einsatz pro Frage: {0}–{1} Chips", [
                  poker.minStake,
                  poker.maxStake ?? context.tr("alle"),
                ]),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            for (final team in game.teams.values)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Icon(
                        Icons.circle,
                        size: 12,
                        color: paintedTeamColor(context, team.colorValue),
                      ),
                    ),
                    const SizedBox(width: QuizmoSpace.sm),
                    Expanded(
                      child: Text(
                        context.tr("{0}: {1} Chips · Einsatz: {2}", [
                          team.name,
                          poker.chips[team.id] ?? 0,
                          poker.wagers[team.id] ?? "–",
                        ]),
                        style: const TextStyle(
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: QuizmoSpace.md),
            if (poker.betting &&
                poker.questionHidden &&
                poker.stakesBeforeReveal) ...[
              Text(
                context.tr(
                  "Phase 1 · Kategorie „{0}“: Die Teams setzen auf die Kategorie, die Frage ist noch verdeckt.",
                  [poker.category ?? "–"],
                ),
              ),
            ] else if (poker.betting && poker.questionHidden) ...[
              Text(
                context.tr(
                  "Phase 1 · Kategorie „{0}“: Spieler und TV sehen nur die Kategorie. Angriffs-Joker jetzt, danach die Frage aufdecken.",
                  [poker.category ?? "–"],
                ),
              ),
            ],
            if (game.jokers != null) ...[
              const Divider(),
              HostJokerControls(game: game, engine: engine),
            ],
          ],
        ),
      ),
    if (game.knockout != null || (game.jokers != null && game.poker == null))
      DashboardSection.extras: PanelCard(
        title: context.tr(switch ((game.knockout, game.jokers)) {
          (_?, _?) => "Joker und Leben",
          (_?, null) => "Knock-out",
          _ => "Joker",
        }),
        icon: game.knockout != null
            ? Icons.favorite_outline
            : Icons.style_outlined,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (game.knockout != null)
              HostKnockoutControls(game: game, engine: engine),
            if (game.knockout != null && game.jokers != null) const Divider(),
            if (game.jokers != null)
              HostJokerControls(game: game, engine: engine),
          ],
        ),
      ),
    if (game.meme != null)
      DashboardSection.questions: MemeHostSettings(game: game, engine: engine)
    else if (game.jeopardy case final jeopardy?)
      DashboardSection.questions: _WithSlides(
        game: game,
        onShow: (slideId) => engine.add(ShowSlideEvent(slideId)),
        onHide: () => engine.add(const HideSlideEvent()),
        child: JeopardyBoardPanel(
          game: game,
          jeopardy: jeopardy,
          canPick:
              game.isStarted &&
              engineState.canStartQuestion &&
              jeopardy.pendingPickQuestionId == null,
          maxWager: engine.maxDailyDoubleWager(game),
          onSelect: (questionId) =>
              engine.add(SelectJeopardyCellEvent(questionId)),
          onPlaceWager: (wager) =>
              engine.add(PlaceDailyDoubleWagerEvent(wager)),
          onSetOrder: (ids) => engine.add(SetJeopardyOrderEvent(ids)),
          onSetTurn: (teamId) => engine.add(SetJeopardyTurnEvent(teamId)),
          onSetAnswerers: (answerers) =>
              engine.add(SetBoardAnswerersEvent(answerers)),
        ),
      )
    else
      DashboardSection.questions: QuestionBankPanel(
        game: game,
        canStart: game.isStarted && engineState.canStartQuestion,
        onStart: (questionId) => engine.add(StartRoundEvent(questionId)),
        onShowSlide: (slideId) => engine.add(ShowSlideEvent(slideId)),
        onHideSlide: () => engine.add(const HideSlideEvent()),
      ),
    DashboardSection.scoreboard: PanelCard(
      title: game.poker == null
          ? context.tr("Scoreboard · {0}", [context.tr(game.mode.label)])
          : context.tr("Pokerchips · Teams"),
      icon: Icons.leaderboard_outlined,
      child: ScoreboardView(game: game),
    ),
    DashboardSection.corrections: CorrectionHistoryPanel(
      game: game,
      engine: engine,
    ),
    if (game.isFinished)
      DashboardSection.report: SessionReportPanel(
        game: game,
        quizName: quizName,
      ),
    DashboardSection.players: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PlayersPanel(
          game: game,
          connectionsAvailable: connectionsAvailable,
          onSetOrder:
              engineState.canStartRound &&
                  game.jeopardy?.pendingPickQuestionId == null &&
                  game.jeopardy?.pendingDailyDoubleId == null
              ? (ids) => engine.add(SetPlayerOrderEvent(ids))
              : null,
          onKick: (id) => engine.add(KickPlayerEvent(id)),
          onBan: (id) => engine.add(KickPlayerEvent(id, ban: true)),
          onMerge: (source, target) => engine.add(
            MergePlayersEvent(sourcePlayerId: source, targetPlayerId: target),
          ),
          onAssignTeam: (playerId, teamId) =>
              engine.add(AssignTeamEvent(playerId: playerId, teamId: teamId)),
          teamAdmin: TeamAdminActions(
            undoable: engine.undoableRosterChange,
            onUndo: () => engine.add(const UndoRosterChangeEvent()),
            canRestructure:
                engineState.canStartRound &&
                game.jeopardy?.pendingPickQuestionId == null &&
                game.jeopardy?.pendingDailyDoubleId == null &&
                !(game.poker?.betting ?? false),
            onCreateTeam: (name) => engine.add(CreateTeamEvent(name)),
            onRenameTeam: (teamId, name) =>
                engine.add(AdminRenameTeamEvent(teamId: teamId, name: name)),
            onRecolorTeam: (teamId, color) =>
                engine.add(RecolorTeamEvent(teamId: teamId, color: color)),
            onRemoveTeam: (teamId, moveTo) =>
                engine.add(RemoveTeamEvent(teamId, moveToTeamId: moveTo)),
            onMergeTeams: (source, target, add) => engine.add(
              MergeTeamsEvent(
                sourceTeamId: source,
                targetTeamId: target,
                addScores: add,
              ),
            ),
            onDrawTeams: engine.add,
            onScoreAsTeams: () =>
                engine.add(const ChangeGameModeEvent(TeamMode())),
            onRenamePlayer: (playerId, name) =>
                engine.add(RenamePlayerEvent(playerId: playerId, name: name)),
          ),
          onSetAvatarPolicy: (allowed) =>
              engine.add(SetAvatarPolicyEvent(allowed: allowed)),
          onRemoveAvatar: (playerId) =>
              engine.add(RemovePlayerAvatarEvent(playerId)),
          onSetTeamPolicy: ({allowTeamRename, allowTeamCreation}) => engine.add(
            SetTeamPolicyEvent(
              allowTeamRename: allowTeamRename,
              allowTeamCreation: allowTeamCreation,
            ),
          ),
        ),
        SocialHostControls(game: game, engine: engine),
      ],
    ),
  };
}

/// Asks the host to confirm a Jeopardy cell a player picked; shared by the
/// host dashboard and the preview.
class JeopardyPickConfirmation extends StatelessWidget {
  /// Wraps [child] for [engine].
  const JeopardyPickConfirmation({
    required this.engine,
    required this.child,
    super.key,
  });

  /// The engine whose picks are confirmed.
  final QuizEngineBloc engine;

  /// The screen below.
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      BlocListener<QuizEngineBloc, QuizEngineState>(
        bloc: engine,
        listenWhen: (previous, current) =>
            current.game.jeopardy?.pendingPickQuestionId != null &&
            (previous.game.jeopardy?.pendingPickQuestionId !=
                    current.game.jeopardy?.pendingPickQuestionId ||
                (previous.game.recoveryPaused &&
                    !current.game.recoveryPaused) ||
                previous.game.jeopardy?.pendingPickPlayerId !=
                    current.game.jeopardy?.pendingPickPlayerId),
        listener: (context, state) async {
          final pick = state.game.jeopardy!;
          final id = pick.pendingPickQuestionId!;
          final playerId = pick.pendingPickPlayerId!;
          final question = state.game.questionById(id);
          final accepted = await showDialog<bool>(
            context: context,
            barrierDismissible: false,
            builder: (dialogContext) => _WhilePickWaits(
              engine: engine,
              questionId: id,
              playerId: playerId,
              child: AlertDialog(
                title: Text(context.tr("Fragenauswahl bestätigen")),
                content: Text(
                  context.tr(
                    "{0} hat {1} für {2} Punkte gewählt.\n\n{3}\n\nBitte bestätige die Auswahl, um die Frage zu öffnen.",
                    [
                      state.game.players[playerId]?.name ?? "Spieler",
                      pick.board.categoryNameOf(id),
                      pick.board.pointsFor(id),
                      markdownToPlain(question?.prompt ?? ''),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(dialogContext, false),
                    child: Text(context.tr("Ablehnen")),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(dialogContext, true),
                    child: Text(context.tr("Bestätigen")),
                  ),
                ],
              ),
            ),
          );
          if (!engine.isClosed) {
            engine.add(
              ConfirmQuestionPickEvent(
                questionId: id,
                playerId: playerId,
                accepted: accepted == true,
              ),
            );
          }
        },
        // The grading pop-up never overlaps a pick: a pick needs an idle round.
        child: AdmissionRequestHost(
          access: engine.access,
          child: GradingHost(engine: engine, child: child),
        ),
      );
}

/// Closes the dialog around [child] once the pick no longer waits for the
/// host: the autopilot confirmed it, or the player was removed.
class _WhilePickWaits extends StatelessWidget {
  const _WhilePickWaits({
    required this.engine,
    required this.questionId,
    required this.playerId,
    required this.child,
  });

  final QuizEngineBloc engine;
  final String questionId;
  final String playerId;
  final Widget child;

  bool _waits(QuizEngineState state) =>
      state.game.jeopardy?.pendingPickQuestionId == questionId &&
      state.game.jeopardy?.pendingPickPlayerId == playerId;

  @override
  Widget build(BuildContext context) =>
      BlocListener<QuizEngineBloc, QuizEngineState>(
        bloc: engine,
        listenWhen: (previous, current) => _waits(previous) && !_waits(current),
        listener: (context, _) {
          if (ModalRoute.of(context)?.isCurrent ?? false) {
            Navigator.pop(context);
          }
        },
        child: child,
      );
}

/// Switches between solo and team scoring; shared by dashboard and preview.
class GameModeMenu extends StatelessWidget {
  /// Creates the menu for [engine].
  const GameModeMenu({required this.engine, super.key});

  /// The engine whose mode changes.
  final QuizEngineBloc engine;

  @override
  Widget build(BuildContext context) => PopupMenuButton<GameMode>(
    tooltip: context.tr("Game mode"),
    icon: const Icon(Icons.tune),
    onSelected: (mode) => engine.add(ChangeGameModeEvent(mode)),
    itemBuilder: (_) => [
      PopupMenuItem<GameMode>(
        value: const SoloMode(),
        child: Text(context.tr("Solo scoring")),
      ),
      PopupMenuItem<GameMode>(
        value: const TeamMode(),
        child: Text(context.tr("Team scoring (shared buzzer)")),
      ),
      PopupMenuItem<GameMode>(
        value: const TeamMode(sharedBuzzer: false),
        child: Text(context.tr("Team scoring (individual buzzers)")),
      ),
    ],
  );
}

/// A board has no question list, so its slides get their own card below it.
class _WithSlides extends StatelessWidget {
  const _WithSlides({
    required this.game,
    required this.onShow,
    required this.onHide,
    required this.child,
  });

  final GameState game;
  final ValueChanged<String> onShow;
  final VoidCallback onHide;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (game.slides.isEmpty) return child;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        child,
        PanelCard(
          title: context.tr("Zwischenfolien"),
          icon: Icons.slideshow_outlined,
          child: Column(
            children: [
              for (final slide in game.slides)
                SlideControlRow(
                  game: game,
                  slide: slide,
                  onShow: onShow,
                  onHide: onHide,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Warns while a TV waits for somebody to allow sound on it.
class _BlockedTvNotice extends StatelessWidget {
  const _BlockedTvNotice({required this.screens});

  final MediaScreens screens;

  @override
  Widget build(BuildContext context) => StreamBuilder<bool>(
    stream: screens.changes,
    initialData: screens.anyBlocked,
    builder: (context, snapshot) => snapshot.data ?? false
        ? Padding(
            key: const ValueKey('tv-media-blocked'),
            padding: const EdgeInsets.only(bottom: QuizmoSpace.md),
            child: Row(
              children: [
                Icon(
                  Icons.volume_off,
                  color: Theme.of(context).colorScheme.error,
                ),
                const SizedBox(width: QuizmoSpace.sm),
                Expanded(
                  child: Text(
                    context.tr(
                      'Der Browser am TV blockiert die Wiedergabe mit Ton. Bitte am TV bestätigen.',
                    ),
                  ),
                ),
              ],
            ),
          )
        : const SizedBox.shrink(),
  );
}

/// Tells the host that every team that can bet placed its stake, so the
/// betting can be closed.
class AllStakesInNotice extends StatelessWidget {
  const AllStakesInNotice({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = QuizmoColors.of(context);
    return Container(
      key: const ValueKey('all-stakes-in'),
      margin: const EdgeInsets.symmetric(vertical: QuizmoSpace.sm),
      padding: const EdgeInsets.all(QuizmoSpace.md),
      decoration: BoxDecoration(
        color: colors.successContainer,
        borderRadius: BorderRadius.circular(QuizmoRadius.md),
      ),
      child: Row(
        children: [
          Icon(Icons.check_circle, color: colors.onSuccessContainer),
          const SizedBox(width: QuizmoSpace.md),
          Expanded(
            child: Text(
              context.tr(
                "Alle Einsätze sind da. Du kannst die Einsätze jetzt schließen.",
              ),
              style: TextStyle(
                color: colors.onSuccessContainer,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Joker overview of the host: what every team has left, the plays of the
/// question on stage (revocable) and the form to play a joker for a team.
/// Shared by poker games (during the betting) and standard and Jeopardy
/// games (while the answers are open).
class HostJokerControls extends StatelessWidget {
  /// Creates the controls for [game].
  const HostJokerControls({
    required this.game,
    required this.engine,
    super.key,
  });

  final GameState game;
  final QuizEngineBloc engine;

  @override
  Widget build(BuildContext context) {
    final jokers = game.jokers!;
    final poker = game.poker;
    final revocable = poker != null
        ? poker.betting
        : game.round.question != null &&
              game.round.status != RoundStatus.revealed;
    final playable = poker != null
        ? poker.betting && game.round.question != null
        : game.round.status.acceptsInput && game.round.question != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final team in game.teams.values)
          Text(
            context.tr("{0} · Joker übrig: {1}", [
              team.name,
              jokers.jokers
                  .map(
                    (joker) =>
                        '${jokerName(context, joker)} '
                        '${jokers.remainingFor(team.id, joker)}',
                  )
                  .join(', '),
            ]),
          ),
        for (final (index, line) in jokerPlayLines(context, game).indexed)
          Row(
            children: [
              Expanded(child: Text(line)),
              if (revocable)
                TextButton(
                  onPressed: () => engine.add(
                    RevokeJokerEvent(
                      teamId: jokers.plays[index].teamId,
                      jokerId: jokers.plays[index].jokerId,
                    ),
                  ),
                  child: Text(context.tr("Zurücknehmen")),
                ),
            ],
          ),
        if (playable)
          JokerPlayForm(
            game: game,
            onUse: (jokerId, teamId, target) => engine.add(
              UseJokerEvent(
                jokerId: jokerId,
                teamId: teamId,
                targetTeamId: target,
              ),
            ),
          ),
      ],
    );
  }
}

/// Lives of every knock-out participant with host corrections (#102). The
/// buttons are only active while no answers are open.
class HostKnockoutControls extends StatelessWidget {
  /// Creates the controls for [game].
  const HostKnockoutControls({
    required this.game,
    required this.engine,
    super.key,
  });

  final GameState game;
  final QuizEngineBloc engine;

  @override
  Widget build(BuildContext context) {
    final knockout = game.knockout!;
    final editable = !game.round.status.acceptsInput && !game.recoveryPaused;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final line in knockoutLines(context, game))
          Text(line, style: Theme.of(context).textTheme.titleSmall),
        for (final id in game.participantIds)
          Row(
            children: [
              Expanded(
                child: Text(
                  [
                    game.participantName(id) ?? id,
                    ?livesLabel(context.tr, game, id),
                    ?eliminationLabel(context.tr, game, id),
                  ].join(' · '),
                ),
              ),
              IconButton(
                key: ValueKey('lives-minus-$id'),
                tooltip: context.tr("Ein Leben abziehen"),
                onPressed: editable && knockout.livesOf(id) > 0
                    ? () => engine.add(AdjustLivesEvent(id, -1))
                    : null,
                icon: const Icon(Icons.remove_circle_outline),
              ),
              IconButton(
                key: ValueKey('lives-plus-$id'),
                tooltip: context.tr("Ein Leben dazugeben"),
                onPressed: editable
                    ? () => engine.add(AdjustLivesEvent(id, 1))
                    : null,
                icon: const Icon(Icons.add_circle_outline),
              ),
            ],
          ),
      ],
    );
  }
}

/// The step that ends the current phase before the answers of a Pokerchips
/// question, for the live round: the same place as every other next step.
Widget? _stakesAction(
  BuildContext context,
  QuizEngineBloc engine,
  GameState game,
) {
  final poker = game.poker;
  if (poker == null || !poker.betting) return null;
  final (event, label) = switch (poker) {
    PokerState(questionHidden: true, stakesBeforeReveal: true) => (
      const OpenPokerAnswersEvent(),
      "Einsätze schließen & Frage aufdecken",
    ),
    PokerState(questionHidden: true) => (
      const RevealPokerQuestionEvent(),
      "Frage aufdecken",
    ),
    _ => (
      const OpenPokerAnswersEvent(),
      "Einsätze schließen & Antworten öffnen",
    ),
  };
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (event is OpenPokerAnswersEvent && poker.allStakesIn(game.teams.keys))
        const Padding(
          padding: EdgeInsets.only(bottom: QuizmoSpace.sm),
          child: AllStakesInNotice(),
        ),
      FilledButton(
        key: const ValueKey('stakes-action'),
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
        onPressed: () => engine.add(event),
        child: Text(context.tr(label), textAlign: TextAlign.center),
      ),
    ],
  );
}
