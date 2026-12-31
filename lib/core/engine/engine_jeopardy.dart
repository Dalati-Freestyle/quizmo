part of 'quiz_engine_bloc.dart';

/// Jeopardy board: picks, Daily Double, turns and steal rounds.
extension _JeopardyRules on QuizEngineBloc {
  // --------------------------------------------------------------- jeopardy ---

  void _onSelectJeopardyCell(
    SelectJeopardyCellEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    final game = event.playerId == null
        ? state.game.copyWith(isStarted: true)
        : state.game;
    final jeopardy = game.jeopardy;
    if (jeopardy == null) {
      emit(state.copyWith(notice: 'This session has no Jeopardy board.'));
      return;
    }
    if (event.playerId != null && !_mayPick(game, event.playerId!)) return;
    if (game.isFinished) {
      emit(state.copyWith(notice: 'Das Quiz ist schon beendet.'));
      return;
    }
    if (jeopardy.pendingDailyDoubleId != null ||
        jeopardy.pendingPickQuestionId != null) {
      return;
    }
    if (!state.canStartRound) {
      emit(state.copyWith(notice: 'Finish the current question first.'));
      return;
    }
    final id = event.questionId;
    final question = game.questionById(id);
    final points = jeopardy.board.pointsFor(id);
    if (question == null || points == null) {
      emit(state.copyWith(notice: 'That question is not on the board.'));
      return;
    }
    if (game.completedQuestionIds.contains(id)) {
      emit(state.copyWith(notice: 'That question was already played.'));
      return;
    }

    if (event.playerId != null) {
      emit(
        _publish(
          game.copyWith(
            jeopardy: jeopardy.copyWith(
              pendingPickQuestionId: id,
              pendingPickPlayerId: event.playerId,
            ),
          ),
        ),
      );
      return;
    }
    if (jeopardy.board.isDailyDouble(id)) {
      _graceTimer?.cancel();
      emit(
        _publish(
          game.copyWith(
            round: RoundState.idle,
            jeopardy: jeopardy.copyWith(
              pendingDailyDoubleId: id,
              activePoints: null,
              activeIsDailyDouble: false,
              isStealRound: false,
              missedId: null,
            ),
          ),
          notice: 'Daily Double! Place the wager.',
        ),
      );
      return;
    }

    _beginBoardRound(
      game,
      question,
      points: points,
      isDailyDouble: false,
      emit: emit,
    );
  }

  void _onConfirmQuestionPick(
    ConfirmQuestionPickEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    final game = state.game;
    final jeopardy = game.jeopardy;
    if (jeopardy == null ||
        jeopardy.pendingPickQuestionId != event.questionId ||
        jeopardy.pendingPickPlayerId != event.playerId) {
      return;
    }
    final mayPick = game.mayPickQuestion(event.playerId);
    emit(
      _publish(
        game.copyWith(
          jeopardy: jeopardy.copyWith(
            pendingPickQuestionId: null,
            pendingPickPlayerId: null,
          ),
        ),
      ),
    );
    if (event.accepted && mayPick) {
      _onSelectJeopardyCell(SelectJeopardyCellEvent(event.questionId), emit);
    }
  }

  void _onPlaceDailyDoubleWager(
    PlaceDailyDoubleWagerEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    final game = state.game;
    final jeopardy = game.jeopardy;
    final pendingId = jeopardy?.pendingDailyDoubleId;
    final question = pendingId == null ? null : game.questionById(pendingId);
    if (jeopardy == null || question == null) {
      emit(state.copyWith(notice: 'No Daily Double is waiting for a wager.'));
      return;
    }

    if (event.playerId != null &&
        (!_mayPick(game, event.playerId!) || event.questionId != pendingId)) {
      return;
    }
    final maxWager = maxDailyDoubleWager(game);
    if (event.wager < 1 || event.wager > maxWager) {
      emit(
        state.copyWith(notice: 'The wager must be between 1 and $maxWager.'),
      );
      return;
    }

    _beginBoardRound(
      game,
      question,
      points: event.wager,
      isDailyDouble: true,
      emit: emit,
    );
  }

  /// Applies to the next question; the one on stage keeps its rule.
  void _onSetBoardAnswerers(
    SetBoardAnswerersEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    final jeopardy = state.game.jeopardy;
    if (jeopardy == null || jeopardy.answerers == event.answerers) return;
    emit(
      _publish(
        state.game.copyWith(
          jeopardy: jeopardy.copyWith(answerersOverride: event.answerers),
        ),
      ),
    );
  }

  void _onSetJeopardyTurn(
    SetJeopardyTurnEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    final game = state.game;
    final jeopardy = game.jeopardy;
    if (jeopardy == null) {
      emit(state.copyWith(notice: 'This session has no Jeopardy board.'));
      return;
    }
    if (jeopardy.pendingDailyDoubleId != null ||
        jeopardy.pendingPickQuestionId != null) {
      return;
    }
    if (!game.participantIds.contains(event.teamId)) {
      emit(state.copyWith(notice: 'Unknown team.'));
      return;
    }
    if (!state.canStartRound) {
      emit(state.copyWith(notice: 'The turn cannot change during a question.'));
      return;
    }
    emit(
      _publish(
        game.copyWith(jeopardy: jeopardy.copyWith(currentTeamId: event.teamId)),
        notice: '${game.participantName(event.teamId)} picks next.',
      ),
    );
  }

  bool _mayPick(GameState game, String playerId) {
    return game.mayPickQuestion(playerId);
  }

  void _beginBoardRound(
    GameState game,
    Question question, {
    required int points,
    required bool isDailyDouble,
    required Emitter<QuizEngineState> emit,
  }) {
    _graceTimer?.cancel();
    final jeopardy = game.jeopardy!;
    final phase = _categoryPhase(game, question);
    emit(
      _publish(
        game.copyWith(
          poker: game.poker?.copyWith(
            wagers: const {},
            roundStartChips: {
              for (final id in game.poker!.chips.keys)
                id: game.poker!.ownedBy(id),
            },
            settledTeamIds: const {},
            betting: true,
            stakesRevealed: false,
            questionHidden: phase.hidden,
            category: phase.hidden ? question.category : null,
            stakesBeforeReveal: phase.stakesFirst,
          ),
          jokers: game.jokers?.copyWith(plays: const []),
          activeSlide: phase.slide,
          round: RoundState(
            question: question,
            status: RoundStatus.acceptingAnswers,
            startedAtHostMicros: _now(),
            snowflake: game.snowflake,
            verbal: _verbalFor(game, question),
            buzzerOpenForAll:
                !isDailyDouble &&
                jeopardy.answerers.opensForAll(
                  isBuzzer: question is BuzzerQuestion,
                ),
          ),
          jeopardy: jeopardy.copyWith(
            pendingDailyDoubleId: null,
            activePoints: points,
            activeIsDailyDouble: isDailyDouble,
            isStealRound: false,
            missedId: null,
          ),
        ),
        notice: 'Round started: ${markdownToPlain(question.prompt)}',
      ),
    );
  }

  /// Whether the picking team failed and the board lets the others try.
  bool _canOpenSteal(GameState game) {
    final jeopardy = game.jeopardy;
    final question = game.round.question;
    if (jeopardy == null || question == null) return false;
    if (game.round.buzzerAnswerCorrect) return false;
    if (game.round.buzzerOpenForAll) return false;
    if (!jeopardy.hasActiveQuestion || jeopardy.isStealRound) return false;
    if (!jeopardy.canSteal || jeopardy.currentTeamId == null) return false;
    if (game.participantIds.length < 2) return false;
    // A right answer that hints reduced to 0 points is still no miss.
    final points = jeopardy.activePoints ?? 0;
    if (game.round.hintDeduction > 0 &&
        game.round.answers.values.any(
          (answer) =>
              (points * (game.round.accuracyFor(answer) ?? 0)).round() > 0,
        )) {
      return false;
    }
    return !game.scores.history.any(
      (event) => event.questionId == question.id && event.points > 0,
    );
  }

  /// Restarts the question on stage for the teams other than the picker.
  GameState _openStealRound(GameState game) {
    _graceTimer?.cancel();
    game = _recordReportRound(game);
    return game.copyWith(
      round: RoundState(
        question: game.round.question,
        resolvedAttempts: game.round.resolvedAttempts,
        lockedOutPlayerIds: game.round.lockedOutPlayerIds,
        status: RoundStatus.acceptingAnswers,
        startedAtHostMicros: _now(),
        snowflake: game.snowflake,
        verbal: game.round.verbal,
        // The other teams saw the hints too.
        hintTimesMicros: game.round.hintTimesMicros,
      ),
      jeopardy: game.jeopardy!.copyWith(
        isStealRound: true,
        missedId:
            game.round.answers.isEmpty && game.round.buzzerVerdicts.isEmpty
            ? null
            : game.jeopardy!.currentTeamId,
      ),
    );
  }

  /// The rule that scores [question] in [game].
  ///
  /// On a board the points come from the row (or the wager) instead of the
  /// rule stored on the question, which keeps every question kind usable on
  /// every row.
  ScoringRule _ruleFor(GameState game, Question question) {
    final jeopardy = game.jeopardy;
    final points = jeopardy?.activePoints;
    if (jeopardy == null || points == null) return question.scoringRule;
    final risksPoints =
        jeopardy.activeIsDailyDouble || jeopardy.board.penalizeWrongAnswers;
    return FixedPointsRule(
      correctPoints: points,
      wrongPoints: risksPoints ? -points : 0,
    );
  }

  /// What a wrong answer costs in [game], `null` when [_ruleFor] decides: on
  /// a board only if wrong answers cost points at all, and never on a Daily
  /// Double, which risks its wager.
  WrongPenalty? _penaltyFor(GameState game) => switch (game.jeopardy) {
    final jeopardy? =>
      jeopardy.board.penalizeWrongAnswers && !jeopardy.activeIsDailyDouble
          ? jeopardy.board.wrongPenalty
          : null,
    null => game.wrongPenalty,
  };

  /// Whether everybody (with shared answers: every team) that may answer did.
  bool _everyoneAnswered(GameState game) {
    final expected = game.expectedAnswerers;
    return expected.isNotEmpty && expected.every(game.hasAnswered);
  }

  /// The team that picks after [currentId], following the roster order.
  String? _nextTeamId(GameState game, String? currentId) {
    final ids = game.selectionOrder;
    if (ids.isEmpty) return null;
    final index = currentId == null ? -1 : ids.indexOf(currentId);
    return ids[(index + 1) % ids.length];
  }
}
