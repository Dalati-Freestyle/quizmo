part of 'quiz_engine_bloc.dart';

/// Buzzer: presses, grace window, lock, judging and reopening.
extension _BuzzerRules on QuizEngineBloc {
  void _onReopenBuzzer(ReopenBuzzerEvent event, Emitter<QuizEngineState> emit) {
    final game = state.game;
    final round = game.round;
    if (round.question is! BuzzerQuestion ||
        round.status == RoundStatus.revealed ||
        round.status == RoundStatus.idle ||
        (game.poker?.betting ?? false) ||
        (round.status == RoundStatus.locked &&
            (round.activePlayerId != null ||
                (round.duel?.isRunning ?? false)))) {
      return;
    }
    if (round.buzzerAnswerCorrect) {
      return;
    }
    if (game.poker != null && _pokerEveryoneSettled(game)) return;
    _graceTimer?.cancel();
    emit(
      _publish(
        game.copyWith(
          round: round.copyWith(
            status: RoundStatus.acceptingAnswers,
            startedAtHostMicros: _now(),
            timerRestartedAtHostMicros: null,
            duel: null,
            activePlayerId: null,
            buzzerQueue: const [],
            lockedOutPlayerIds: event.forAll
                ? {
                    for (final player in game.players.values)
                      if (game.poker?.settledTeamIds.contains(player.teamId) ??
                          false)
                        player.id,
                  }
                : round.lockedOutPlayerIds,
            buzzerOpenForAll:
                round.buzzerOpenForAll ||
                (event.forAll &&
                    !(game.jeopardy?.activeIsDailyDouble ?? false)),
          ),
        ),
        notice: event.forAll
            ? 'Buzzer für alle freigegeben.'
            : 'Buzzer freigegeben. Alle übrigen Spieler dürfen erneut buzzern.',
      ),
    );
  }

  void _onBuzzerPress(BuzzerPressEvent event, Emitter<QuizEngineState> emit) {
    final game = state.game;
    final round = game.round;
    final press = event.press;

    final rejection = _rejectSubmission(
      round,
      press.playerId,
      press.questionId,
      press.hostTimestampMicros,
    );
    if (rejection != null) {
      emit(state.copyWith(notice: rejection));
      return;
    }
    if (round.question is! BuzzerQuestion) {
      emit(state.copyWith(notice: 'This round has no buzzer.'));
      return;
    }
    if (round.release?.holdsAt(press.hostTimestampMicros) ?? false) {
      // Too early, but without any consequence: the device may press again.
      emit(state.copyWith(notice: 'Der Buzzer ist noch nicht freigegeben.'));
      return;
    }
    if (round.lockedOutPlayerIds.contains(press.playerId)) {
      emit(state.copyWith(notice: 'Player is locked out for this round.'));
      return;
    }
    if (round.buzzerQueue.any((queued) => queued.playerId == press.playerId)) {
      return;
    }

    final wasEmpty = round.buzzerQueue.isEmpty;
    final queue = [...round.buzzerQueue, press]
      ..sort((a, b) => _comparePresses(round.duel, a, b));

    emit(
      _publish(
        game.copyWith(
          tvMediaPaused: true,
          round: round.copyWith(
            buzzerQueue: queue,
            acceptedElapsedMicros: {
              ...round.acceptedElapsedMicros,
              press.playerId: round
                  .timerElapsedAt(press.hostTimestampMicros)
                  .inMicroseconds,
            },
          ),
        ),
        notice:
            '${game.players[press.playerId]?.name ?? press.playerId} buzzed.',
      ),
    );

    if (!wasEmpty) return;
    // Time was up already: now only this press's own wait counts.
    _draftTimer?.cancel();
    _startGraceWindow();
  }

  void _onLockBuzzer(LockBuzzerEvent event, Emitter<QuizEngineState> emit) {
    _graceTimer?.cancel();
    final game = state.game;
    final round = game.round;
    if (round.status != RoundStatus.acceptingAnswers && _draftWait == null) {
      return;
    }

    if (round.nextCandidate == null) return;
    _draftTimer?.cancel();
    _draftWait = null;
    final tied = _tiedPresses(game);
    if (tied.isNotEmpty) return _startDuel(tied, emit);
    _giveFloor(game, emit);
  }

  /// Hands the floor to the first in the queue of [game].
  void _giveFloor(GameState game, Emitter<QuizEngineState> emit) {
    final round = game.round;
    final winner = round.nextCandidate;
    if (winner == null) return emit(_publish(game));
    emit(
      _publish(
        game.copyWith(
          round: round.copyWith(
            status: RoundStatus.locked,
            activePlayerId: winner.playerId,
            lockedOutPlayerIds: {
              ...round.lockedOutPlayerIds,
              ..._sharedBuzzerLockouts(game, winner.playerId),
            },
          ),
        ),
        notice:
            '${game.players[winner.playerId]?.name ?? winner.playerId} has the floor.',
      ),
    );
  }

  void _onJudgeBuzzer(JudgeBuzzerEvent event, Emitter<QuizEngineState> emit) {
    final before = state.game;
    var game = state.game;
    var round = game.round;
    final question = round.question;
    final activeId = round.activePlayerId;

    if (question is! BuzzerQuestion ||
        round.status != RoundStatus.locked ||
        activeId == null ||
        (event.playerId != null && event.playerId != activeId) ||
        (event.questionId != null && event.questionId != question.id) ||
        (event.startedAtHostMicros != null &&
            event.startedAtHostMicros != round.startedAtHostMicros) ||
        (event.resolvedAttempts != null &&
            event.resolvedAttempts != round.resolvedAttempts)) {
      emit(state.copyWith(notice: 'Nothing to judge right now.'));
      return;
    }

    QuizEngineState publishJudgment(GameState updated, {String? notice}) =>
        _publish(
          _recordJudgment(
            before,
            updated,
            activeId,
            CorrectionKind.buzzer,
            before.round.buzzerVerdicts[activeId],
            event.wasCorrect ? 1 : 0,
            event.reason,
          ),
          notice: notice,
        );

    round = round.copyWith(
      buzzerVerdicts: {
        ...round.buzzerVerdicts,
        activeId: event.wasCorrect ? 1 : 0,
      },
    );
    game = game.copyWith(round: round);
    final continueAutomatically =
        autoContinueBuzzer &&
        !question.hostEndsRound &&
        question.retryLimit == null;

    if (game.poker != null) {
      final teamId = game.players[activeId]!.teamId!;
      final settled = _settlePoker(game, teamId, event.wasCorrect);
      final locked = {
        ...round.lockedOutPlayerIds,
        ...game.players.values
            .where((p) => p.teamId == teamId)
            .map((p) => p.id),
      };
      final remaining = round.buzzerQueue
          .where((p) => !locked.contains(p.playerId))
          .toList();
      final updated = settled.copyWith(
        round: round.copyWith(
          status: continueAutomatically
              ? RoundStatus.acceptingAnswers
              : RoundStatus.locked,
          activePlayerId: null,
          buzzerQueue: continueAutomatically ? remaining : const [],
          lockedOutPlayerIds: locked,
          resolvedAttempts: round.resolvedAttempts + 1,
        ),
      );
      final done = _pokerEveryoneSettled(updated);
      emit(
        publishJudgment(
          done && !question.hostEndsRound && !round.hasSoftTimer
              ? _reveal(
                  updated.copyWith(
                    allAnswersRevision: game.allAnswersRevision + 1,
                  ),
                )
              : updated,
        ),
      );
      if (!done && continueAutomatically && remaining.isNotEmpty) {
        add(const LockBuzzerEvent());
      }
      return;
    }

    final rank = round.rankOf(activeId);
    final press = rank >= 0 ? round.buzzerQueue[rank] : null;
    final atHostMicros = press?.hostTimestampMicros ?? _now();

    final delta = applyJoker(
      applyHintDeduction(
        evaluateSubmission(
          _ruleFor(game, question),
          ScoringContext(
            isCorrect: event.wasCorrect,
            elapsed: Duration(
              microseconds:
                  round.acceptedElapsedMicros[activeId] ??
                  round.elapsedAt(atHostMicros).inMicroseconds,
            ),
            timeLimit: question.timeLimit,
            rank: round.resolvedAttempts,
            attempt: round.resolvedAttempts + 1,
          ),
          penalty: _penaltyFor(game),
          total: game.competingScoreOf(activeId),
        ),
        round.hintDeductionAt(atHostMicros),
      ).revealed(round.revealPointShareAt(atHostMicros)),
      game.jokers?.coveringJoker(game.players[activeId]?.teamId ?? ''),
    );
    final scores = game.scores.apply(
      playerId: activeId,
      questionId: question.id,
      delta: delta,
      atHostMicros: atHostMicros,
    );
    final playerName = game.players[activeId]?.name ?? activeId;
    // Only the points: the reason is English and repeats what the notice says.
    final points = delta.signedPoints;

    if (event.wasCorrect) {
      emit(
        publishJudgment(
          question.hostEndsRound || round.hasSoftTimer
              ? game.copyWith(
                  scores: scores,
                  round: round.copyWith(
                    activePlayerId: null,
                    buzzerQueue: const [],
                    resolvedAttempts: round.resolvedAttempts + 1,
                    buzzerAnswerCorrect: true,
                  ),
                )
              : _reveal(game.copyWith(scores: scores)),
          notice: '$playerName was right ($points).',
        ),
      );
      return;
    }

    // Wrong answer on the board: the picking team's miss either hands the
    // question to the other teams or ends it.
    if (game.jeopardy case final jeopardy? when jeopardy.hasActiveQuestion) {
      if (!jeopardy.isStealRound && !round.buzzerOpenForAll) {
        final missed = game.copyWith(
          scores: scores,
          round: round.copyWith(
            activePlayerId: null,
            buzzerQueue: const [],
            resolvedAttempts: round.resolvedAttempts + 1,
            lockedOutPlayerIds: question.lockOutOnMiss
                ? {...round.lockedOutPlayerIds, activeId}
                : round.lockedOutPlayerIds,
          ),
        );
        if (_canOpenSteal(missed)) {
          final steal = _openStealRound(missed);
          emit(
            publishJudgment(
              continueAutomatically
                  ? steal
                  : steal.copyWith(
                      round: steal.round.copyWith(status: RoundStatus.locked),
                    ),
              notice:
                  '$playerName missed ($points). The other teams may steal.',
            ),
          );
        } else {
          emit(
            publishJudgment(
              continueAutomatically && !round.hasSoftTimer
                  ? _reveal(missed)
                  : missed,
              notice: '$playerName missed ($points).',
            ),
          );
        }
        return;
      }
    }

    // Wrong answer: drop that press and offer the floor to the next in line.
    final remaining = round.buzzerQueue
        .where((queued) => queued.playerId != activeId)
        .toList(growable: false);
    final lockedOut = question.lockOutOnMiss
        ? {...round.lockedOutPlayerIds, activeId}
        : round.lockedOutPlayerIds;
    final next = round.copyWith(
      activePlayerId: null,
      buzzerAnswerCorrect: false,
      status: continueAutomatically
          ? RoundStatus.acceptingAnswers
          : RoundStatus.locked,
      startedAtHostMicros: round.startedAtHostMicros,
      buzzerQueue: continueAutomatically ? remaining : const [],
      answers: round.answers,
      lockedOutPlayerIds: lockedOut,
      resolvedAttempts: round.resolvedAttempts + 1,
      buzzerOpenForAll: round.buzzerOpenForAll,
      buzzerVerdicts: round.buzzerVerdicts,
    );

    emit(
      publishJudgment(
        game.copyWith(scores: scores, round: next),
        notice: continueAutomatically
            ? '$playerName missed ($points). Buzzer is open again.'
            : '$playerName hat falsch geantwortet ($points). Buzzer freigeben oder Runde beenden.',
      ),
    );

    if (continueAutomatically && remaining.isNotEmpty) {
      add(const LockBuzzerEvent());
    }
  }

  void _startGraceWindow() {
    _graceTimer?.cancel();
    _graceTimer = _createTimer(buzzerGraceWindow, () {
      if (!isClosed) add(const LockBuzzerEvent());
    });
  }
}
