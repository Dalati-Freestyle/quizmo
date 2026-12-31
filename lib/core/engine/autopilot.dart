/// Autopilot (#103): plays a quiz without a quizmaster. It only adds the
/// ordinary engine events a host would add (start, close, reveal, next,
/// finish); the host can take over at any time.
///
/// A phase with a clear end (answers, stakes, votes, memes) ends with its time
/// limit or, without one, once everybody who is connected is done (#225).
/// Only phases without such an end have a configurable pause.
///
/// Questions a host must judge (buzzer, manual grading, verbal answers) are
/// skipped; the host may still play them by hand.
library;

import 'dart:async';

import '../models/models.dart';
import 'meme_party_rules.dart';
import 'quiz_engine_event.dart';

/// Pauses of the autopilot, for phases that have no end of their own.
final class AutopilotSettings {
  const AutopilotSettings({
    this.pauseBeforeQuestion = const Duration(seconds: 6),
    this.pauseAfterReveal = const Duration(seconds: 10),
  });

  /// Range of every pause the host can enter.
  static const minimumPause = Duration(seconds: 1);
  static const maximumPause = Duration(hours: 1);

  /// The pause in [text] (whole seconds), or `null` when it is none.
  static Duration? parsePause(String text) {
    final seconds = int.tryParse(text.trim());
    if (seconds == null) return null;
    final pause = Duration(seconds: seconds);
    return pause < minimumPause || pause > maximumPause ? null : pause;
  }

  /// Before a question (and on a slide or a poker category).
  final Duration pauseBeforeQuestion;

  /// How long a solution stays on screen.
  final Duration pauseAfterReveal;

  AutopilotSettings copyWith({
    Duration? pauseBeforeQuestion,
    Duration? pauseAfterReveal,
  }) => AutopilotSettings(
    pauseBeforeQuestion: pauseBeforeQuestion ?? this.pauseBeforeQuestion,
    pauseAfterReveal: pauseAfterReveal ?? this.pauseAfterReveal,
  );
}

/// How long a finished phase stays open, so the last input can be changed.
const Duration autopilotDonePause = Duration(seconds: 3);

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

/// How many participants (teams or players) the phase on stage still waits
/// for, or `null` when it does not end by everybody being done: it has a time
/// limit, belongs to the host or is a pause. Disconnected players are waited
/// for until the host removes them; who is out of the game holds nobody up.
int? autopilotWaitsFor(GameState game) {
  if (!game.isStarted || game.isFinished || game.recoveryPaused) return null;
  bool joined(String id) => game.players.containsKey(id);

  if (game.meme case final meme?) {
    if (meme.deadlineMicros != null) return null;
    final players = meme.assignments.keys.where(joined);
    switch (meme.phase) {
      case MemePhase.writing:
        return players.where((id) => !meme.entries.containsKey(id)).length;
      case MemePhase.voting:
        return meme.votesComplete ? 0 : memeVoteWaitsFor(game, meme).length;
      case MemePhase.finaleVote:
        return meme.votesComplete ? 0 : memeFinaleWaitsFor(game, meme).length;
      case MemePhase.lobby ||
          MemePhase.roundResult ||
          MemePhase.finaleShow ||
          MemePhase.finaleResult ||
          MemePhase.finished:
        return null;
    }
  }

  final teamsWithPlayers = {
    for (final player in game.players.values) ?player.teamId,
  };
  final poker = game.poker;
  if (poker != null && poker.betting) {
    if (!poker.acceptsStakes) return null;
    return teamsWithPlayers
        .where((id) => poker.availableFor(id) > 0 && !poker.hasPlaced(id))
        .length;
  }

  final round = game.round;
  final question = round.question;
  if (question == null || !autopilotPlays(game, question)) return null;
  if (round.voting) {
    final voters = {
      for (final player in game.players.values) ?game.participantId(player),
    };
    bool mayVote(String voter) => round.gallery.any(
      (entry) => game.participantId(game.players[entry.playerId]) != voter,
    );
    return voters
        .where((id) => !round.votes.containsKey(id) && mayVote(id))
        .length;
  }
  if (round.status != RoundStatus.acceptingAnswers || question.hasTimeLimit) {
    return null;
  }
  final expected = game.expectedAnswerers.where(
    (answerer) => !answerer.team || teamsWithPlayers.contains(answerer.id),
  );
  // Who is out only answers for practice, unless nobody else is left.
  final playing = expected.where((answerer) {
    if (poker != null) return (poker.wagers[answerer.id] ?? 0) > 0;
    final id = answerer.team
        ? answerer.id
        : game.participantId(game.players[answerer.id]);
    return id == null || game.eliminatedAt(id) == null;
  });
  return (playing.isEmpty ? expected : playing)
      .where((answerer) => !game.hasAnswered(answerer))
      .length;
}

/// The next step of the autopilot in [game] at host time [nowMicros], or
/// `null` when it waits (for the engine's own timer, the players or the host).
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

  // Everybody is done; an empty room waits for its players.
  final done = game.players.isNotEmpty && autopilotWaitsFor(game) == 0;

  // A Meme-Party moves through writing and rating by itself while it has
  // clocks (deadlines, everybody done, the pause after a rated meme). Without
  // them the autopilot moves the vote on once everybody rated (#116, #135,
  // #225).
  if (game.meme case final meme?) {
    return switch (meme.phase) {
      MemePhase.writing when done => const AutopilotStep(
        CloseMemeWritingEvent(),
        autopilotDonePause,
        'Abgabe wird geschlossen',
      ),
      MemePhase.voting when done => AutopilotStep(
        NextMemeEvent(votingIndex: meme.votingIndex),
        left(memeVotePause, meme.votesCompleteAtMicros),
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
            : memeFinaleAhead(game).isNotEmpty
            ? 'Finale startet'
            : 'Meme-Party wird beendet',
      ),
      // Without a clock ("Bewerten ohne Zeitlimit") the memes of the finale
      // wait for somebody to move on.
      MemePhase.finaleShow when meme.deadlineMicros == null => AutopilotStep(
        NextMemeFinaleEvent(step: meme.finale?.step),
        left(
          Duration(
            seconds: MemeFinale.showSeconds(meme.finale?.memes.length ?? 0),
          ),
          meme.phaseStartedAtMicros,
        ),
        'Nächstes Meme',
      ),
      MemePhase.finaleVote when done => AutopilotStep(
        NextMemeFinaleEvent(step: meme.finale?.step),
        left(memeVotePause, meme.votesCompleteAtMicros),
        'Meme des Abends wird gezeigt',
      ),
      MemePhase.finaleResult => AutopilotStep(
        const StartMemeRoundEvent(),
        settings.pauseAfterReveal,
        'Meme-Party wird beendet',
      ),
      MemePhase.writing ||
      MemePhase.voting ||
      MemePhase.finaleShow ||
      MemePhase.finaleVote ||
      MemePhase.finished => null,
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
    return done
        ? const AutopilotStep(
            OpenPokerAnswersEvent(),
            autopilotDonePause,
            'Einsätze werden geschlossen',
          )
        : null;
  }
  final jeopardy = game.jeopardy;
  // A player picked a cell: without a quizmaster nobody else confirms it.
  // Questions only the host can play are declined.
  if (jeopardy?.pendingPickQuestionId case final id?) {
    final picked = game.questionById(id);
    return AutopilotStep(
      ConfirmQuestionPickEvent(
        questionId: id,
        playerId: jeopardy!.pendingPickPlayerId ?? '',
        accepted: picked != null && autopilotPlays(game, picked),
      ),
      autopilotDonePause,
      'Fragenauswahl wird bestätigt',
    );
  }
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
    // On a board the others may steal after a miss, which only the reveal
    // offers; ending the round would skip it.
    final QuizEngineEvent close = jeopardy == null
        ? const EndRoundEvent()
        : const RevealRoundEvent();
    // A question the host started by hand stays with the host.
    if (!autopilotPlays(game, question)) return null;
    if (round.release?.isWaiting ?? false) return null;
    if (question.hasTimeLimit) {
      // The engine closes a hard limit itself.
      if (!question.softTimeLimit) return null;
      return AutopilotStep(
        close,
        left(
          question.timeLimit + const Duration(seconds: 1),
          round.timerStartedAtHostMicros ?? round.startedAtHostMicros,
        ),
        'Antworten werden geschlossen',
      );
    }
    // The engine closes the answers with the last one (teams: after a
    // countdown). This is for players who are out and only practise.
    if (!done || round.answerDeadlineMicros != null) return null;
    return AutopilotStep(
      close,
      autopilotDonePause,
      'Antworten werden geschlossen',
    );
  }
  if (question != null && round.status == RoundStatus.locked) {
    if (round.checkingLate || (round.duel?.isRunning ?? false)) return null;
    if (round.manualGrading) return null;
    if (round.voting) {
      return done
          ? const AutopilotStep(
              RevealRoundEvent(),
              autopilotDonePause,
              'Abstimmung wird beendet',
            )
          : null;
    }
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
    // Slides at the end (without a question) come before the end.
    final ids = {for (final question in game.questionBank) question.id};
    final last = game.slides
        .where(
          (slide) =>
              slide.category == null &&
              !ids.contains(slide.beforeQuestionId) &&
              !game.shownSlideIds.contains(slide.id),
        )
        .firstOrNull;
    if (last != null) {
      return AutopilotStep(
        ShowSlideEvent(last.id),
        game.showsSlide ? settings.pauseBeforeQuestion : pause,
        'Folie wird gezeigt',
      );
    }
    final ending = game.showsSlide ? settings.pauseBeforeQuestion : pause;
    // Questions only the host can play stay unplayed.
    return game.canFinish
        ? AutopilotStep(const FinishQuizEvent(), ending, 'Quiz wird beendet')
        : game.canFinishEarly
        ? AutopilotStep(
            const FinishQuizEvent(early: true),
            ending,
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

  /// What [planned] belongs to, `null` once it happened.
  Object? _moment;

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
    _moment = null;
    if (!_changes.isClosed) _changes.add(null);
  }

  void _plan(GameState game) {
    final step = nextAutopilotStep(game, now(), settings: settings);
    // A pause runs on when something else changes meanwhile (somebody joins
    // or reconnects); otherwise a busy lobby would never get past it.
    final moment = step == null
        ? null
        : (
            step.event,
            step.delay,
            game.round.startedAtHostMicros,
            game.round.status,
            game.activeSlide?.id,
            game.meme?.phase,
            game.meme?.round,
          );
    if (moment != null &&
        moment == _moment &&
        step!.delay != autopilotDonePause) {
      return;
    }
    _timer?.cancel();
    _moment = moment;
    planned = step;
    // Never faster than this, even when a step is refused.
    final delay = step == null || step.delay > minimumDelay
        ? step?.delay
        : minimumDelay;
    dueMicros = delay == null ? null : now() + delay.inMicroseconds;
    if (step != null) {
      _timer = createTimer(delay!, () {
        _moment = null;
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
