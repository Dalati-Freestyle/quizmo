part of 'quiz_engine_bloc.dart';

/// Publishing, scoring, reveal and the session report.
extension _ScoringRules on QuizEngineBloc {
  // --------------------------------------------------------------- helpers ---

  /// Wraps [game] into a state, stamping it with the current host clock.
  QuizEngineState _publish(GameState game, {String? notice}) {
    // The reaction game (#174) ends when the quiz starts, whatever starts it.
    if (game.warmup != null &&
        (game.isStarted || game.round.question != null)) {
      game = game.copyWith(warmup: null);
    }
    game = _withModeOfTeams(game);
    game = _withValidTeamAnswers(game);
    game = _withPictureStages(game);
    game = _withGallery(game);
    game = _withMemeQueues(game);
    game = _withDuel(_withBuzzerRelease(game));
    if (game.round.answerDeadlineMicros != null &&
        (!game.round.status.acceptsInput || !_everyoneAnswered(game))) {
      game = game.copyWith(
        round: game.round.copyWith(answerDeadlineMicros: null),
      );
    }
    _roundTimer?.cancel();
    _countdownTimer?.cancel();
    var round = game.round;
    if (_draftWait case final wait?
        when wait.questionId != round.question?.id ||
            wait.startedAt != round.startedAtHostMicros ||
            round.status == RoundStatus.revealed) {
      _draftTimer?.cancel();
      _draftWait = null;
    }
    final checkingLate = _draftWait?.late ?? false;
    if (round.checkingLate != checkingLate) {
      round = round.copyWith(checkingLate: checkingLate);
      game = game.copyWith(round: round);
    }
    _drafts.removeWhere(
      (_, draft) => !QuizEngineBloc._belongsToRound(draft, round),
    );
    game = _recordReportRound(game);
    if (round.answerDeadlineMicros case final deadline?
        when !game.recoveryPaused) {
      final remaining = deadline - _now();
      _countdownTimer = _createTimer(
        Duration(microseconds: remaining < 0 ? 0 : remaining),
        () {
          if (!isClosed) {
            add(EndAnswerCountdownEvent(deadlineMicros: deadline));
          }
        },
      );
    }
    final question = round.question;
    final start = round.startedAtHostMicros;
    if (question != null &&
        question.hasTimeLimit &&
        start != null &&
        round.timerStartedAtHostMicros != null &&
        !game.recoveryPaused &&
        !round.hasSoftTimer &&
        round.status.acceptsInput &&
        !(game.poker?.betting ?? false)) {
      // A team with extra time (joker) keeps the round open; the others
      // are refused at their own limit.
      final remaining =
          round.timerStartedAtHostMicros! +
          question.timeLimit.inMicroseconds +
          game.roundExtraTime.inMicroseconds -
          _now();
      _roundTimer = _createTimer(
        Duration(microseconds: remaining < 0 ? 0 : remaining),
        () {
          if (!isClosed) add(ExpireRoundEvent(question.id, start));
        },
      );
    }
    _scheduleMemeTimer(game);
    return QuizEngineState(
      game: game.copyWith(
        hostTimeMicros: game.recoveryPaused ? game.hostTimeMicros : _now(),
        tvMediaPaused:
            game.round.question?.id != state.game.round.question?.id ||
                game.activeSlide?.id != state.game.activeSlide?.id ||
                (game.round.status == RoundStatus.revealed &&
                    state.game.round.status != RoundStatus.revealed)
            ? false
            : game.tvMediaPaused,
      ),
      notice: notice,
    );
  }

  GameState _recordReportRound(GameState game) {
    final round = game.round;
    if (round.question == null ||
        round.startedAtHostMicros == null ||
        (game.poker?.betting ?? false)) {
      return game;
    }
    if (state.game.recoveryPaused && !game.recoveryPaused) {
      final oldStart = state.game.round.startedAtHostMicros;
      final shift =
          round.startedAtHostMicros! - (oldStart ?? round.startedAtHostMicros!);
      final restoredIndex = game.reportRounds.lastIndexWhere(
        (record) =>
            record.round.question?.id == round.question?.id &&
            record.round.startedAtHostMicros == oldStart &&
            (round.status == RoundStatus.revealed ||
                record.isSteal == (game.jeopardy?.isStealRound ?? false)),
      );
      game = game.copyWith(
        reportRounds: [
          for (final (index, record) in game.reportRounds.indexed)
            if (index == restoredIndex)
              record.withRound(
                round,
                presses: {
                  for (final entry in record.presses.entries)
                    entry.key: BuzzerPress(
                      playerId: entry.value.playerId,
                      questionId: entry.value.questionId,
                      clientTimestampMicros:
                          entry.value.clientTimestampMicros + shift,
                      clockOffsetMicros: entry.value.clockOffsetMicros,
                    ),
                },
              )
            else
              record,
        ],
      );
    }
    final index = game.reportRounds.lastIndexWhere(
      (entry) =>
          entry.round.question?.id == round.question?.id &&
          entry.round.startedAtHostMicros == round.startedAtHostMicros &&
          (round.status == RoundStatus.revealed ||
              entry.isSteal == (game.jeopardy?.isStealRound ?? false)),
    );
    final previous = index < 0 ? null : game.reportRounds[index];
    final frozen = previous?.round.status == RoundStatus.revealed;
    final poker = game.poker;
    final record = ReportRound(
      round: frozen ? previous!.round : round,
      players: frozen
          ? previous!.players
          : {...?previous?.players, ...game.players},
      teamNames: frozen
          ? previous!.teamNames
          : {
              ...?previous?.teamNames,
              for (final team in game.teams.values) team.id: team.name,
            },
      eligiblePlayerIds: {
        ...?previous?.eligiblePlayerIds,
        if (!frozen &&
            round.status != RoundStatus.revealed &&
            !(poker?.betting ?? false))
          for (final player in game.players.values)
            if (game.mayAnswerQuestion(player.id) &&
                (poker == null ||
                    (poker.wagers[player.teamId] ?? 0) > 0 ||
                    (poker.chips[player.teamId] ?? 0) == 0))
              player.id,
      },
      disconnectedPlayerIds: {
        ...?previous?.disconnectedPlayerIds,
        if (!frozen)
          for (final player in game.players.values)
            if (!player.isConnected) player.id,
        if (!frozen)
          ...?previous?.players.keys.where(
            (id) => !game.players.containsKey(id),
          ),
      },
      presses: {
        ...?previous?.presses,
        for (final press in round.buzzerQueue) press.playerId: press,
      },
      playerScores: {...?previous?.playerScores, ...game.scores.byPlayer},
      chips: Map.of(poker?.chips ?? const {}),
      wagers: Map.of(poker?.wagers ?? const {}),
      practiceTeamIds: {
        ...?previous?.practiceTeamIds,
        if (poker != null &&
            !poker.betting &&
            !frozen &&
            round.status != RoundStatus.revealed)
          for (final id in game.teams.keys)
            if ((poker.wagers[id] ?? 0) == 0 && (poker.chips[id] ?? 0) == 0) id,
      },
      isSteal: previous?.isSteal ?? game.jeopardy?.isStealRound ?? false,
      isDailyDouble:
          previous?.isDailyDouble ??
          game.jeopardy?.activeIsDailyDouble ??
          false,
      pointsAtStake: previous?.pointsAtStake ?? game.jeopardy?.activePoints,
    );
    final records = [...game.reportRounds];
    if (index < 0) {
      records.add(record);
    } else {
      records[index] = record;
    }
    return game.copyWith(reportRounds: records);
  }

  /// One-based number of the question on stage in the order of play.
  int _playedQuestionNumber(GameState game) {
    final index = game.reportRounds.lastIndexWhere(
      (entry) =>
          entry.round.question?.id == game.round.question?.id &&
          entry.round.startedAtHostMicros == game.round.startedAtHostMicros,
    );
    return index < 0
        ? game.playedQuestions() + 1
        : game.playedQuestions(until: index);
  }

  /// Marks the round revealed and files the question as played.
  ///
  /// A question played from the board also passes the pick on to the next team.
  GameState _reveal(GameState game) {
    if (game.poker case final poker?) {
      for (final teamId in poker.wagers.keys) {
        game = _settlePoker(game, teamId, false);
      }
      game = game.copyWith(
        poker: game.poker!
            .copyWith(betting: false)
            .withEliminations(_playedQuestionNumber(game)),
      );
    }
    game = _settleKnockout(game);
    final question = game.round.question;
    final jeopardy = game.jeopardy;
    // The last reveal does not finish the game: guests keep seeing the
    // solution until the host finishes it (`FinishQuizEvent`).
    return game.copyWith(
      round: game.round.copyWith(status: RoundStatus.revealed),
      roundHistory: game.revealMode == SolutionRevealMode.atEnd
          ? [
              ...game.roundHistory,
              game.round.copyWith(status: RoundStatus.revealed),
            ]
          : game.roundHistory,
      completedQuestionIds: question == null
          ? game.completedQuestionIds
          : {...game.completedQuestionIds, question.id},
      jeopardy: jeopardy == null || !jeopardy.hasActiveQuestion
          ? jeopardy
          : jeopardy.copyWith(
              currentTeamId: _nextTeamId(game, jeopardy.currentTeamId),
              isStealRound: false,
            ),
    );
  }

  /// Returns why a submission is inadmissible, or `null` when it is accepted.
  String? _rejectSubmission(
    RoundState round,
    String playerId,
    String questionId,
    int atMicros,
  ) {
    final wait = _draftWait;
    if (!round.status.acceptsInput &&
        (wait == null || atMicros >= wait.endMicros)) {
      return 'Round is not accepting input.';
    }
    final question = round.question;
    if (question == null) return 'No question on stage.';
    if (question.id != questionId) return 'Submission targets a stale round.';
    // The moment of the press decides; how late it may arrive is limited,
    // because only the device itself knows that moment.
    final end = _ownEnd(round, playerId);
    if (end != null &&
        (atMicros >= end || _now() >= end + expiryGrace.inMicroseconds)) {
      return 'Zeit abgelaufen. Antworten sind geschlossen.';
    }
    if (state.game.players[playerId]?.isConnected != true) {
      return 'Unknown or disconnected player.';
    }
    return _rejectParticipant(round, playerId);
  }

  /// When the time of [playerId] is up on the host clock, with the extra time
  /// of the own team; `null` without a hard limit.
  int? _ownEnd(RoundState round, String playerId) {
    final game = state.game;
    final question = round.question;
    final start = round.timerStartedAtHostMicros;
    if (question == null ||
        start == null ||
        !question.hasTimeLimit ||
        round.hasSoftTimer ||
        (game.poker?.betting ?? false)) {
      return null;
    }
    final extra = game.jokers?.extraTimeFor(game.players[playerId]?.teamId);
    return start +
        question.timeLimit.inMicroseconds +
        (extra ?? Duration.zero).inMicroseconds;
  }

  /// Why [playerId] may not answer the question on stage in this format.
  String? _rejectParticipant(
    RoundState round,
    String playerId, {
    GameState? of,
  }) {
    final game = of ?? state.game;
    if (game.poker case final poker?) {
      final teamId = game.players[playerId]?.teamId;
      if (poker.betting) return 'Die Einsatzphase läuft noch.';
      if (teamId == null ||
          ((poker.wagers[teamId] ?? 0) < 1 && (poker.chips[teamId] ?? 0) > 0)) {
        return 'Dein Team hat keinen Einsatz.';
      }
      if (poker.settledTeamIds.contains(teamId)) {
        return 'Dein Team wurde bereits gewertet.';
      }
    }
    if (game.jeopardy case final jeopardy?) {
      final participant = game.participantId(game.players[playerId]);
      if (!round.buzzerOpenForAll && !jeopardy.mayAnswer(participant)) {
        return jeopardy.isStealRound
            ? 'Only the other teams may steal this question.'
            : 'The picking team answers first.';
      }
    }
    return null;
  }

  /// Team mates that are locked out because the mode uses one shared buzzer.
  Set<String> _sharedBuzzerLockouts(GameState game, String winnerId) {
    switch (game.mode) {
      case TeamMode(sharedBuzzer: true):
        final teamId = game.players[winnerId]?.teamId;
        if (teamId == null) return const <String>{};
        return game.players.values
            .where((player) => player.teamId == teamId && player.id != winnerId)
            .map((player) => player.id)
            .toSet();
      case TeamMode():
      case SoloMode():
        return const <String>{};
    }
  }

  /// Books the points of every multiple choice submission of the round.
  GameState _scoreAnswers(GameState game, Question question) {
    final round = game.round;
    if (game.poker != null) {
      var result = game;
      for (final answer in round.answers.values) {
        result = _settlePoker(
          result,
          game.players[answer.playerId]!.teamId!,
          round.accuracyFor(answer) == 1,
        );
      }
      return result;
    }
    final submissions = round.answers.values.toList(growable: false)
      ..sort(compareAnswerOrder);

    var scores = game.scores;
    var correctRank = 0;
    final rule = _ruleFor(game, question);
    final penalty = _penaltyFor(game);
    for (final answer in submissions) {
      final accuracy =
          round.accuracyFor(answer) ??
          (throw StateError('Cannot score an ungraded answer.'));
      final isCorrect = accuracy > 0;
      final delta = applyJoker(
        applyHintDeduction(
          evaluateAccuracy(
            rule,
            ScoringContext(
              isCorrect: isCorrect,
              elapsed: Duration(
                microseconds:
                    round.acceptedElapsedMicros[answer.playerId] ??
                    round.elapsedAt(answer.hostTimestampMicros).inMicroseconds,
              ),
              timeLimit: question.timeLimit,
              // A wrong answer would have been the next right one.
              rank: correctRank,
            ),
            accuracy,
            penalty: penalty,
            total: game.competingScoreOf(answer.playerId),
          ),
          // Only the hints visible when the answer was given count.
          round.hintDeductionAt(answer.hostTimestampMicros),
        ).revealed(round.revealPointShareAt(answer.hostTimestampMicros)),
        game.jokers?.coveringJoker(game.players[answer.playerId]?.teamId ?? ''),
      );
      if (isCorrect) correctRank++;
      scores = scores.apply(
        playerId: answer.playerId,
        questionId: question.id,
        delta: delta,
        atHostMicros: answer.hostTimestampMicros,
      );
    }
    return game.copyWith(scores: scores);
  }
}
