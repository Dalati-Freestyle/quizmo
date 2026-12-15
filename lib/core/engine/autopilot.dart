/// Autopilot (#103): plays a quiz without a quizmaster. It only adds the
/// ordinary engine events a host would add (start, close, reveal, next,
/// finish) after configurable pauses; the host can take over at any time.
///
/// Questions a host must judge (buzzer, manual grading, verbal answers) are
/// skipped; the host may still play them by hand.
library;

import 'dart:async';

import '../models/models.dart';
import 'quiz_engine_event.dart';

/// Pauses of the autopilot.
final class AutopilotSettings {
  const AutopilotSettings({
    this.pauseBeforeQuestion = const Duration(seconds: 6),
    this.pauseAfterReveal = const Duration(seconds: 10),
    this.openAnswerTime = const Duration(seconds: 60),
    this.bettingTime = const Duration(seconds: 30),
  });

  /// Before a question (and on a slide).
  final Duration pauseBeforeQuestion;

  /// How long a solution stays on screen.
  final Duration pauseAfterReveal;

  /// Answer time of questions without a time limit.
  final Duration openAnswerTime;

  /// Poker: time to bet before the betting closes.
  final Duration bettingTime;
}

/// What the autopilot does next: [event] after [delay].
final class AutopilotStep {
  const AutopilotStep(this.event, this.delay, this.label);

  final QuizEngineEvent event;
  final Duration delay;

  /// German message key of what happens (shown to the host).
  final String label;
}

/// Whether the autopilot can play [question] on its own.
bool autopilotPlays(GameState game, Question question) =>
    !question.requiresManualGrading &&
    question.answeredByEveryone &&
    !game.verbalAnswers;

/// The next question the autopilot starts, or `null` when none is left.
Question? autopilotNextQuestion(GameState game) {
  final board = game.jeopardy?.board;
  final ids = board != null
      ? _byRow(board)
      : [for (final question in game.questionBank) question.id];
  for (final id in ids) {
    if (game.completedQuestionIds.contains(id)) continue;
    final question = game.questionById(id);
    if (question != null && autopilotPlays(game, question)) return question;
  }
  return null;
}

/// Board questions row by row (cheapest first), left to right.
List<String> _byRow(JeopardyBoard board) {
  final rows = board.categories.fold<int>(
    0,
    (most, category) =>
        category.cells.length > most ? category.cells.length : most,
  );
  return [
    for (var row = 0; row < rows; row++)
      for (final category in board.categories) ?category.cellAt(row).questionId,
  ];
}

/// The next step of the autopilot in [game] at host time [nowMicros], or
/// `null` when it waits (for the engine's own timer or for the host).
AutopilotStep? nextAutopilotStep(
  GameState game,
  int nowMicros, {
  AutopilotSettings settings = const AutopilotSettings(),
}) {
  if (!game.isStarted || game.isFinished || game.recoveryPaused) return null;
  final round = game.round;
  final question = round.question;
  Duration left(Duration total, int? since) {
    final elapsed = since == null ? 0 : nowMicros - since;
    final rest = total.inMicroseconds - elapsed;
    return Duration(microseconds: rest < 0 ? 0 : rest);
  }

  // A Meme-Party moves through writing and rating by itself while it has
  // clocks (deadlines, everybody done, the pause after a rated meme). Without
  // them the autopilot closes the writing and moves the vote on, so it plays
  // a whole party (#116, #135).
  if (game.meme case final meme?) {
    return switch (meme.phase) {
      MemePhase.writing when meme.deadlineMicros == null => AutopilotStep(
        const CloseMemeWritingEvent(),
        left(settings.openAnswerTime, meme.phaseStartedAtMicros),
        'Abgabe wird geschlossen',
      ),
      MemePhase.voting when meme.deadlineMicros == null => AutopilotStep(
        NextMemeEvent(votingIndex: meme.votingIndex),
        meme.votesComplete
            ? left(memeVotePause, meme.votesCompleteAtMicros)
            : left(settings.openAnswerTime, meme.phaseStartedAtMicros),
        'Nächstes Meme',
      ),
      MemePhase.lobby => AutopilotStep(
        const StartMemeRoundEvent(),
        settings.pauseBeforeQuestion,
        'Meme-Runde startet',
      ),
      MemePhase.roundResult => AutopilotStep(
        const StartMemeRoundEvent(),
        settings.pauseAfterReveal,
        meme.round < meme.rounds
            ? 'Nächste Meme-Runde startet'
            : 'Meme-Party wird beendet',
      ),
      MemePhase.writing || MemePhase.voting || MemePhase.finished => null,
    };
  }
  final poker = game.poker;
  if (poker != null && poker.betting) {
    if (poker.questionHidden && !poker.stakesBeforeReveal) {
      return AutopilotStep(
        const RevealPokerQuestionEvent(),
        left(settings.pauseBeforeQuestion, round.startedAtHostMicros),
        'Frage wird aufgedeckt',
      );
    }
    return AutopilotStep(
      const OpenPokerAnswersEvent(),
      left(settings.bettingTime, round.startedAtHostMicros),
      'Einsätze werden geschlossen',
    );
  }
  final jeopardy = game.jeopardy;
  if (jeopardy?.pendingDailyDoubleId case final id?) {
    return AutopilotStep(
      PlaceDailyDoubleWagerEvent(
        jeopardy!.board.pointsFor(id) ?? 0,
        questionId: id,
      ),
      const Duration(seconds: 3),
      'Daily-Double-Einsatz wird gesetzt',
    );
  }
  if (question != null && round.status == RoundStatus.acceptingAnswers) {
    // A question the host started by hand stays with the host.
    if (!autopilotPlays(game, question)) return null;
    if (question.hasTimeLimit && !question.softTimeLimit) return null;
    final total = question.hasTimeLimit
        ? question.timeLimit + const Duration(seconds: 1)
        : settings.openAnswerTime;
    return AutopilotStep(
      const EndRoundEvent(),
      left(total, round.timerStartedAtHostMicros ?? round.startedAtHostMicros),
      'Antworten werden geschlossen',
    );
  }
  if (question != null && round.status == RoundStatus.locked) {
    if (round.manualGrading) return null;
    return const AutopilotStep(
      RevealRoundEvent(),
      Duration(seconds: 2),
      'Lösung wird gezeigt',
    );
  }
  if (round.status != RoundStatus.idle &&
      round.status != RoundStatus.revealed) {
    return null;
  }
  final pause = round.status == RoundStatus.revealed
      ? settings.pauseAfterReveal
      : settings.pauseBeforeQuestion;
  final next = autopilotNextQuestion(game);
  if (next == null) {
    // Questions only the host can play stay unplayed.
    return game.canFinish
        ? AutopilotStep(const FinishQuizEvent(), pause, 'Quiz wird beendet')
        : game.canFinishEarly
        ? AutopilotStep(
            const FinishQuizEvent(early: true),
            pause,
            'Quiz wird beendet',
          )
        : null;
  }
  // An interstitial slide before the next question comes first.
  final slide = game.slides
      .where(
        (slide) =>
            slide.beforeQuestionId == next.id &&
            !game.shownSlideIds.contains(slide.id),
      )
      .firstOrNull;
  if (slide != null && game.activeSlide?.id != slide.id) {
    return AutopilotStep(ShowSlideEvent(slide.id), pause, 'Folie wird gezeigt');
  }
  return AutopilotStep(
    StartRoundEvent(next.id),
    game.showsSlide ? settings.pauseBeforeQuestion : pause,
    'Nächste Frage startet',
  );
}

/// Runs [nextAutopilotStep] against an engine: after every state change the
/// planned step is replaced. Uses the engine's clock and timers, so the
/// preview simulates it like a real game.
final class Autopilot {
  Autopilot({
    required this.add,
    required this.state,
    required this.states,
    required this.now,
    required this.createTimer,
  });

  final void Function(QuizEngineEvent) add;
  final GameState Function() state;
  final Stream<GameState> states;
  final int Function() now;
  final Timer Function(Duration, void Function()) createTimer;

  AutopilotSettings settings = const AutopilotSettings();

  static const minimumDelay = Duration(milliseconds: 300);
  final _changes = StreamController<void>.broadcast(sync: true);
  StreamSubscription<GameState>? _subscription;
  Timer? _timer;

  /// The step waiting to happen and its host time, for the host's view.
  AutopilotStep? planned;
  int? dueMicros;

  bool get enabled => _subscription != null;

  /// Fires whenever [enabled] or [planned] changes.
  Stream<void> get changes => _changes.stream;

  void start([AutopilotSettings? settings]) {
    if (settings != null) this.settings = settings;
    _subscription ??= states.listen(_plan);
    _plan(state());
  }

  void stop() {
    unawaited(_subscription?.cancel());
    _subscription = null;
    _timer?.cancel();
    planned = null;
    dueMicros = null;
    if (!_changes.isClosed) _changes.add(null);
  }

  void _plan(GameState game) {
    _timer?.cancel();
    final step = nextAutopilotStep(game, now(), settings: settings);
    planned = step;
    // Never faster than this, even when a step is refused.
    final delay = step == null || step.delay > minimumDelay
        ? step?.delay
        : minimumDelay;
    dueMicros = delay == null ? null : now() + delay.inMicroseconds;
    if (step != null) {
      _timer = createTimer(delay!, () {
        if (enabled) add(step.event);
      });
    }
    if (!_changes.isClosed) _changes.add(null);
  }

  Future<void> close() async {
    if (_changes.isClosed) return;
    stop();
    await _changes.close();
  }
}
