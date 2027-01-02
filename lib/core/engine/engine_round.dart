part of 'quiz_engine_bloc.dart';

/// Round flow: starting questions, answers, grading, ending, reveal and reset.
extension _RoundRules on QuizEngineBloc {
  void _onEndRound(EndRoundEvent event, Emitter<QuizEngineState> emit) {
    final game = state.game;
    final question = game.round.question;
    if (question == null ||
        game.round.status == RoundStatus.revealed ||
        game.round.voting ||
        (game.poker?.betting ?? false)) {
      return;
    }
    _graceTimer?.cancel();
    if (_waitsForDrafts(game, _now(), event, emit)) return;
    _endRound(_settleDrafts(game, _now()), emit);
  }

  void _endRound(GameState game, Emitter<QuizEngineState> emit) {
    final question = game.round.question!;
    if (_closesForVote(game, emit)) return;
    if (_closesForGrading(game, emit)) return;
    if (_awaitManualGrades(game, emit)) return;
    final scored = question is BuzzerQuestion
        ? game
        : _scoreAnswers(game, question);
    emit(_publish(_reveal(scored), notice: 'Runde beendet.'));
  }

  // ---------------------------------------------------------------- round ---

  void _onStartRound(StartRoundEvent event, Emitter<QuizEngineState> emit) {
    if (state.game.isFinished) {
      emit(state.copyWith(notice: 'Das Quiz ist schon beendet.'));
      return;
    }
    if (state.game.round.manualGrading && !state.canStartRound) {
      emit(state.copyWith(notice: 'Finish the current question first.'));
      return;
    }
    final game = state.game.copyWith(isStarted: true);
    if (game.jeopardy != null) {
      // On a board every round starts by picking a cell, so that the points,
      // the turn rotation and the answer restrictions cannot be bypassed.
      _onSelectJeopardyCell(SelectJeopardyCellEvent(event.questionId), emit);
      return;
    }
    if (game.poker != null &&
        (!state.canStartRound ||
            game.completedQuestionIds.contains(event.questionId))) {
      return;
    }
    final question = game.questionById(event.questionId);
    if (question == null) {
      emit(state.copyWith(notice: 'Unknown question "${event.questionId}".'));
      return;
    }

    // "Category slide before every question": the slide comes first, the
    // next start shows the question. Pokerchips shows it in its category
    // phase instead.
    final categorySlide = game.categorySlideFor(question);
    final running =
        game.round.question != null &&
        game.round.status != RoundStatus.revealed;
    if (game.categorySlides &&
        game.poker == null &&
        categorySlide != null &&
        !running &&
        !game.recoveryPaused &&
        game.activeSlide?.id != categorySlide.id) {
      emit(
        _publish(
          game.copyWith(
            activeSlide: categorySlide,
            shownSlideIds: {...game.shownSlideIds, categorySlide.id},
          ),
          notice: 'Kategorie-Folie gezeigt. Erneut starten zeigt die Frage.',
        ),
      );
      return;
    }

    _graceTimer?.cancel();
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
          ),
        ),
        notice: 'Round started: ${markdownToPlain(question.prompt)}',
      ),
    );
  }

  /// How a Pokerchips question starts: hidden behind its category when a
  /// joker is played before the reveal, or when the host shows category
  /// slides and the category has one (then the teams bet first). The slide
  /// of the category accompanies the phase.
  ({bool hidden, bool stakesFirst, InfoSlide? slide}) _categoryPhase(
    GameState game,
    Question question,
  ) {
    if (game.poker == null) {
      return (hidden: false, stakesFirst: false, slide: null);
    }
    final slide = game.categorySlideFor(question);
    final stakesFirst = game.categorySlides && slide != null;
    final hidden = stakesFirst || _announcesCategory(game);
    return (
      hidden: hidden,
      stakesFirst: stakesFirst,
      slide: hidden ? slide : null,
    );
  }

  void _onNextQuestion(NextQuestionEvent event, Emitter<QuizEngineState> emit) {
    if (state.game.jeopardy != null) {
      emit(state.copyWith(notice: 'Pick the next question on the board.'));
      return;
    }
    final next = state.game.nextPendingQuestion;
    if (next == null) {
      emit(state.copyWith(notice: 'No pending questions left.'));
      return;
    }
    _onStartRound(StartRoundEvent(next.id), emit);
  }

  void _onSubmitAnswer(SubmitAnswerEvent event, Emitter<QuizEngineState> emit) {
    final game = state.game;
    final round = game.round;
    final answer = event.answer;

    final rejection = _rejectSubmission(
      round,
      answer.playerId,
      answer.questionId,
      answer.hostTimestampMicros,
    );
    if (rejection != null) {
      emit(state.copyWith(notice: rejection));
      return;
    }
    if (round.question is BuzzerQuestion ||
        !(round.question?.accepts(answer) ?? false) ||
        !creativeUploads.allows(answer, round.startedAtHostMicros)) {
      emit(state.copyWith(notice: 'Invalid answer for this question.'));
      return;
    }
    final teamId = game.sharedAnswerTeamOf(answer.playerId);
    if (teamId == null && round.answers.containsKey(answer.playerId)) {
      emit(state.copyWith(notice: 'Only the first answer counts.'));
      return;
    }
    final previous = round.lastSubmissionOf(answer.playerId);
    if (previous != null && compareAnswerOrder(answer, previous) <= 0) {
      // A repeated or overtaken frame of the same player.
      return;
    }
    final current = game.teamAnswerOf(teamId);
    if (current != null && round.answerVerdicts.containsKey(current.playerId)) {
      emit(
        state.copyWith(notice: 'Die Antwort des Teams wurde schon bewertet.'),
      );
      return;
    }

    // The last answer of a team counts; the ones before stay on record.
    final updated = _withValidTeamAnswers(
      game.copyWith(
        round: round.copyWith(
          answers: {...round.answers, answer.playerId: answer},
          replacedAnswers: teamId == null || previous == null
              ? null
              : [
                  for (final earlier in round.replacedAnswers)
                    if (earlier != previous) earlier,
                  previous,
                ],
          acceptedElapsedMicros: {
            ...round.acceptedElapsedMicros,
            answer.playerId: round
                .timerElapsedAt(answer.hostTimestampMicros)
                .inMicroseconds,
          },
        ),
      ),
    );

    if (_draftWait case final wait?) {
      // Given in time, arrived after the end.
      emit(_publish(updated));
      if (wait.late && !_lateMayArrive(updated)) {
        add(AdoptDraftsEvent(wait.questionId, wait.startedAt));
      }
      return;
    }
    if (!_everyoneAnswered(updated)) {
      emit(_publish(updated));
      return;
    }
    final announced = updated.copyWith(
      // Replacing an answer does not announce it again.
      allAnswersRevision:
          game.allAnswersRevision +
          (round.answerDeadlineMicros == null ? 1 : 0),
    );
    // Every kind closes once everybody answered, also with a soft time
    // limit: host graded rounds go to grading, the others are revealed.
    if (teamId != null && answerCountdown > Duration.zero) {
      emit(
        _publish(
          announced.copyWith(
            round: announced.round.copyWith(
              answerDeadlineMicros: _countdownEnd(announced.round),
            ),
          ),
        ),
      );
      return;
    }
    _closeAnswered(announced, emit);
  }

  /// Closes the answers of a round that everybody answered.
  void _closeAnswered(GameState game, Emitter<QuizEngineState> emit) {
    if (_closesForVote(game, emit)) return;
    if (!game.round.manualGrading) {
      emit(_publish(game));
      add(const RevealRoundEvent());
      return;
    }
    emit(
      _publish(
        game.copyWith(round: game.round.copyWith(status: RoundStatus.locked)),
      ),
    );
  }

  /// End of a fresh countdown; never later than the time limit.
  int _countdownEnd(RoundState round) {
    final end = _now() + answerCountdown.inMicroseconds;
    final question = round.question!;
    if (!question.hasTimeLimit || round.hasSoftTimer) return end;
    final limit =
        round.timerStartedAtHostMicros! +
        question.timeLimit.inMicroseconds +
        state.game.roundExtraTime.inMicroseconds;
    return limit < end ? limit : end;
  }

  void _onEndAnswerCountdown(
    EndAnswerCountdownEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    final game = state.game;
    final deadline = game.round.answerDeadlineMicros;
    if (deadline == null ||
        !game.round.status.acceptsInput ||
        (event.deadlineMicros != null && event.deadlineMicros != deadline)) {
      return;
    }
    _closeAnswered(
      game.copyWith(round: game.round.copyWith(answerDeadlineMicros: null)),
      emit,
    );
  }

  /// Keeps exactly one answer per team that shares its answer: a judged one,
  /// else the last one its current members sent. Also settles the answers
  /// after players changed teams or were removed.
  GameState _withValidTeamAnswers(GameState game) {
    final round = game.round;
    if (!game.sharesTeamAnswers ||
        round.status == RoundStatus.revealed ||
        round.allSubmissions.isEmpty) {
      return game;
    }
    final answers = <String, AnswerSubmission>{};
    final replaced = <AnswerSubmission>[];
    final valid = <String, AnswerSubmission>{};
    bool judged(AnswerSubmission answer) =>
        round.answers[answer.playerId] == answer &&
        round.answerVerdicts.containsKey(answer.playerId);
    for (final answer in round.allSubmissions) {
      final player = game.players[answer.playerId];
      if (player == null) continue;
      final teamId = player.teamId;
      if (teamId == null) {
        if (round.answers[answer.playerId] == answer) {
          answers[answer.playerId] = answer;
        }
        continue;
      }
      final best = valid[teamId];
      final wins =
          best == null ||
          (judged(answer) != judged(best)
              ? judged(answer)
              : compareAnswerOrder(answer, best) > 0);
      if (wins) {
        if (best != null) replaced.add(best);
        valid[teamId] = answer;
      } else {
        replaced.add(answer);
      }
    }
    for (final answer in valid.values) {
      answers[answer.playerId] = answer;
    }
    return game.copyWith(
      round: round.copyWith(
        answers: answers,
        replacedAnswers: replaced,
        answerVerdicts: {
          for (final entry in round.answerVerdicts.entries)
            if (answers[entry.key] == round.answers[entry.key] &&
                answers.containsKey(entry.key))
              entry.key: entry.value,
        },
      ),
    );
  }

  void _onJudgeAnswer(JudgeAnswerEvent event, Emitter<QuizEngineState> emit) {
    final game = state.game;
    final round = game.round;
    final answered = round.answers.containsKey(event.playerId);
    if (!round.manualGrading ||
        round.question?.id != event.questionId ||
        round.startedAtHostMicros != event.startedAtHostMicros ||
        (round.status != RoundStatus.acceptingAnswers &&
            round.status != RoundStatus.locked) ||
        !(answered || game.mayJudgeVerbally(event.playerId)) ||
        (game.poker?.betting ?? false)) {
      emit(state.copyWith(notice: 'Diese Antwort kann nicht bewertet werden.'));
      return;
    }
    if (round.answerVerdicts[event.playerId] == (event.wasCorrect ? 1 : 0)) {
      return;
    }
    emit(
      _publish(
        _withVerdict(game, event.playerId, event.wasCorrect, event.reason),
      ),
    );
  }

  /// Records the host's verdict on the answer of [playerId]; a spoken answer
  /// without typed text is created by it.
  GameState _withVerdict(
    GameState game,
    String playerId,
    bool correct,
    String? reason,
  ) {
    final round = game.round;
    final answered = round.answers.containsKey(playerId);
    final value = correct ? 1 : 0;
    final now = _now();
    final updated = game.copyWith(
      round: round.copyWith(
        answers: answered
            ? null
            : {
                ...round.answers,
                playerId: VerbalAnswer(
                  playerId: playerId,
                  questionId: round.question!.id,
                  clientTimestampMicros: now,
                ),
              },
        acceptedElapsedMicros: answered
            ? null
            : {
                ...round.acceptedElapsedMicros,
                playerId: round.timerElapsedAt(now).inMicroseconds,
              },
        answerVerdicts: {...round.answerVerdicts, playerId: value},
      ),
    );
    return _recordJudgment(
      game,
      updated,
      playerId,
      CorrectionKind.answer,
      round.answerVerdicts[playerId],
      value,
      reason,
    );
  }

  void _onConfirmGrades(
    ConfirmGradesEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    var game = state.game;
    final round = game.round;
    // A stale or repeated confirmation never judges another round.
    if (game.recoveryPaused ||
        !round.manualGrading ||
        round.status != RoundStatus.locked ||
        _draftWait != null ||
        round.question?.id != event.questionId ||
        round.startedAtHostMicros != event.startedAtHostMicros ||
        (game.poker?.betting ?? false)) {
      emit(state.copyWith(notice: 'Diese Runde kann nicht bewertet werden.'));
      return;
    }
    if (round.answers.keys.any(
      (id) =>
          !event.grades.containsKey(id) &&
          !round.answerVerdicts.containsKey(id),
    )) {
      emit(
        state.copyWith(
          notice: 'Bitte erst alle eingegangenen Antworten bewerten.',
        ),
      );
      return;
    }
    for (final entry in event.grades.entries) {
      if (!game.round.answers.containsKey(entry.key) &&
          !game.mayJudgeVerbally(entry.key)) {
        continue;
      }
      if (game.round.answerVerdicts[entry.key] ==
          (entry.value.correct ? 1 : 0)) {
        continue;
      }
      game = _withVerdict(
        game,
        entry.key,
        entry.value.correct,
        entry.value.reason,
      );
    }
    _revealRound(game, emit);
  }

  /// Closes the answers of a round the host still has to judge.
  /// A creative task judged by vote (#101): closing the answers starts the
  /// vote on the gallery; the host's reveal ends it.
  bool _closesForVote(GameState game, Emitter<QuizEngineState> emit) {
    final round = game.round;
    if (!(round.question?.judgedByVote ?? false) ||
        !round.status.acceptsInput) {
      return false;
    }
    emit(
      _publish(
        game.copyWith(round: round.copyWith(status: RoundStatus.locked)),
        notice: 'Antworten sind geschlossen. Jetzt wird abgestimmt.',
      ),
    );
    return true;
  }

  bool _closesForGrading(GameState game, Emitter<QuizEngineState> emit) {
    final round = game.round;
    if (!round.manualGrading ||
        !round.status.acceptsInput ||
        (round.pendingGradeCount == 0 && round.answerVerdicts.isNotEmpty)) {
      return false;
    }
    emit(
      _publish(
        game.copyWith(round: round.copyWith(status: RoundStatus.locked)),
        notice: 'Antworten sind geschlossen. Bitte bewerten.',
      ),
    );
    return true;
  }

  void _onSetVerbalAnswers(
    SetVerbalAnswersEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    final game = state.game;
    if (game.snowflake != null) {
      emit(
        state.copyWith(
          notice: 'Biggest Snowflake vergleicht die Antworten, mündliche Antworten sind nicht möglich.',
        ),
      );
      return;
    }
    if (game.verbalAnswers == event.enabled) return;
    final round = game.round;
    final question = round.question;
    // A round that was already judged keeps its rules; the setting then
    // applies from the next round on.
    final adjustable =
        question != null &&
        question is! BuzzerQuestion &&
        round.status != RoundStatus.revealed &&
        round.answerVerdicts.isEmpty &&
        !round.answers.values.any((answer) => answer is VerbalAnswer);
    emit(
      _publish(
        game.copyWith(
          verbalAnswers: event.enabled,
          round: adjustable
              ? round.copyWith(
                  verbal: _verbalFor(game, question, enabled: event.enabled),
                )
              : null,
        ),
        notice: event.enabled
            ? 'Mündliche Antworten aktiv: du bewertest jede Antwort selbst.'
            : 'Mündliche Antworten aus.',
      ),
    );
  }

  /// Whether a round of [question] takes its answers aloud.
  bool _verbalFor(GameState game, Question question, {bool? enabled}) =>
      (enabled ?? game.verbalAnswers) &&
      game.snowflake == null &&
      question is! BuzzerQuestion;

  bool _awaitManualGrades(GameState game, Emitter<QuizEngineState> emit) {
    if (game.round.pendingGradeCount == 0) return false;
    emit(
      _publish(
        game.copyWith(round: game.round.copyWith(status: RoundStatus.locked)),
        notice: 'Bitte erst alle eingegangenen Antworten bewerten.',
      ),
    );
    return true;
  }

  GameState _recordJudgment(
    GameState before,
    GameState after,
    String playerId,
    CorrectionKind kind,
    int? beforeValue,
    int afterValue,
    String? reason,
  ) {
    final player = before.players[playerId]!;
    final buzzer = kind == CorrectionKind.buzzer;
    final settledLives = buzzer && before.knockout != after.knockout;
    return after.copyWith(
      corrections: [
        ...before.corrections,
        ManualCorrection(
          id: 'judgment-${before.corrections.length + 1}',
          kind: kind,
          questionId: before.round.question!.id,
          roundStartedAt: before.round.startedAtHostMicros!,
          playerId: playerId,
          teamId: before.mode is TeamMode ? player.teamId : null,
          participantName: before.mode is TeamMode
              ? '${before.teams[player.teamId]?.name ?? player.teamId} / ${player.name}'
              : player.name,
          beforeValue: beforeValue,
          afterValue: afterValue,
          atHostMicros: _now(),
          reason: reason,
          scoreDeltas: {
            for (final id in before.players.keys)
              if (after.scores.scoreOf(id) != before.scores.scoreOf(id))
                id: after.scores.scoreOf(id) - before.scores.scoreOf(id),
          },
          chipDeltas: {
            for (final id in before.poker?.chips.keys ?? const <String>[])
              if (after.poker!.chips[id] != before.poker!.chips[id])
                id: after.poker!.chips[id]! - before.poker!.chips[id]!,
          },
          beforeRound: buzzer ? before.round : null,
          afterRound: buzzer ? after.round : null,
          beforeJeopardy: buzzer ? before.jeopardy : null,
          afterJeopardy: buzzer ? after.jeopardy : null,
          beforePoker: buzzer ? before.poker : null,
          afterPoker: buzzer ? after.poker : null,
          beforeKnockout: settledLives ? before.knockout : null,
          afterKnockout: settledLives ? after.knockout : null,
          beforeFinished: before.isFinished,
          afterFinished: after.isFinished,
          wasCompleted: before.completedQuestionIds.contains(
            before.round.question!.id,
          ),
        ),
      ],
    );
  }

  void _onRevealRound(RevealRoundEvent event, Emitter<QuizEngineState> emit) {
    _graceTimer?.cancel();
    final game = state.game;
    final question = game.round.question;
    if (question == null ||
        game.round.status == RoundStatus.revealed ||
        (game.poker?.betting ?? false)) {
      return;
    }
    if (_waitsForDrafts(game, _now(), event, emit)) return;
    _revealRound(_settleDrafts(game, _now()), emit);
  }

  void _revealRound(GameState game, Emitter<QuizEngineState> emit) {
    final question = game.round.question!;
    if (_closesForVote(game, emit)) return;
    if (_closesForGrading(game, emit)) return;
    if (_awaitManualGrades(game, emit)) return;

    final scored = _scoreRound(game, question);

    // Nobody of the picking team got it right: the others may try.
    if (_canOpenSteal(scored)) {
      emit(
        _publish(
          _openStealRound(scored),
          notice: 'Nobody scored. The other teams may steal.',
        ),
      );
      return;
    }

    emit(_publish(_reveal(scored), notice: 'Round revealed.'));
  }

  /// Books the submitted answers of the round on stage. Buzzer rounds are
  /// scored while judging, so there is nothing left to book.
  GameState _scoreRound(GameState game, Question question) =>
      // Points are resolved per question kind — polymorphism, not a type
      // switch on a string identifier.
      switch (question) {
        MultipleChoiceQuestion() ||
        ShortAnswerQuestion() ||
        OrderingQuestion() ||
        MatchingQuestion() ||
        LocationQuestion() ||
        ImagePinQuestion() ||
        CreativeQuestion() ||
        EstimationQuestion() ||
        TrueFalseQuestion() => _scoreAnswers(game, question),
        BuzzerQuestion() => game,
      };

  void _onCloseRound(CloseRoundEvent event, Emitter<QuizEngineState> emit) {
    final game = state.game;
    if (game.round.status != RoundStatus.revealed) {
      emit(state.copyWith(notice: 'Reveal the round before closing it.'));
      return;
    }
    emit(
      _publish(
        game.copyWith(
          round: RoundState.idle,
          jeopardy: game.jeopardy?.copyWith(
            activePoints: null,
            activeIsDailyDouble: false,
            isStealRound: false,
            missedId: null,
          ),
        ),
      ),
    );
  }

  void _onResetGame(ResetGameEvent event, Emitter<QuizEngineState> emit) {
    _graceTimer?.cancel();
    final game = state.game;
    final teams = game.teams;
    final board = _initialBoard;
    emit(
      _publish(
        GameState(
          // What the host set for the session and the overall standing of the
          // lobby stay, like in the next quiz of a lobby.
          verbalAnswers: game.verbalAnswers,
          categorySlides: game.categorySlides,
          reactionPolicy: game.reactionPolicy,
          chatEnabled: game.chatEnabled,
          chatOnTv: game.chatOnTv,
          teamChat: game.teamChat,
          showAwards: game.showAwards,
          allowAvatars: game.allowAvatars,
          tvSounds: game.tvSounds,
          tvLight: game.tvLight,
          tvRoomCode: game.tvRoomCode,
          tvColorVision: game.tvColorVision,
          lookStyle: game.lookStyle,
          lobbyTotals: game.lobbyTotals,
          mutedPlayerIds: game.mutedPlayerIds,
          allowTeamRename: game.allowTeamRename,
          allowTeamCreation: game.allowTeamCreation,
          mode: game.mode,
          revealMode: game.revealMode,
          snowflake: game.snowflake,
          wrongPenalty: game.wrongPenalty,
          knockout: game.knockout?.reset(),
          poker: game.poker == null
              ? null
              : PokerState.start(
                  game.poker!.startingChips,
                  teams.keys,
                  minStake: game.poker!.minStake,
                  maxStake: game.poker!.maxStake,
                ).copyWith(stakeVisibility: game.poker!.stakeVisibility),
          jokers: game.jokers == null
              ? null
              : JokerState(jokers: game.jokers!.jokers),
          slides: game.slides,
          design: game.design,
          meme: game.meme?.reset(),
          players: game.players,
          playerOrder: game.playerOrder,
          teams: teams,
          questionBank: _initialBank.isEmpty ? game.questionBank : _initialBank,
          totalQuestionCount: _initialBank.isEmpty
              ? game.questionBank.length
              : _initialBank.length,
          jeopardy: board == null
              ? null
              : JeopardyState.start(board, teams.keys).copyWith(
                  turnOrder: game.jeopardy?.turnOrder,
                  answerersOverride: game.jeopardy?.answerersOverride,
                  currentTeamId: game.selectionOrder.firstOrNull,
                ),
          scores: ScoreState(
            byPlayer: {for (final id in game.players.keys) id: 0},
          ),
        ),
        notice: 'Game reset.',
      ),
    );
  }
}
