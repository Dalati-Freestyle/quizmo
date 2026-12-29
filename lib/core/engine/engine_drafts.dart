part of 'quiz_engine_bloc.dart';

/// Drafts: answers typed but not sent yet, adopted when the answers close.
extension _DraftRules on QuizEngineBloc {
  /// Closes the answers of a round whose time is up.
  void _expire(GameState game, Emitter<QuizEngineState> emit) {
    final round = game.round;
    final locked = game.copyWith(
      round: round.copyWith(status: RoundStatus.locked),
    );
    // On a board, running out of time is a miss of the picking team: the
    // other teams may steal right away, as after a wrong answer. A round
    // the host judges stays locked until the grades are confirmed.
    if (locked.jeopardy?.isStealRound == false &&
        !locked.round.manualGrading &&
        !(round.question?.judgedByVote ?? false)) {
      final scored = _scoreRound(locked, round.question!);
      if (_canOpenSteal(scored)) {
        emit(
          _publish(
            _openStealRound(scored),
            notice: 'Zeit abgelaufen. Die anderen Teams dürfen stehlen.',
          ),
        );
        return;
      }
    }
    emit(
      _publish(locked, notice: 'Zeit abgelaufen. Antworten sind geschlossen.'),
    );
  }

  void _onUpdateDraft(UpdateDraftEvent event, Emitter<QuizEngineState> emit) {
    final draft = event.draft;
    final game = state.game;
    final round = game.round;
    final question = round.question;
    if (question == null ||
        !question.supportsDrafts ||
        !QuizEngineBloc._belongsToRound(draft, round) ||
        (game.poker?.betting ?? false) ||
        _rejectParticipant(round, draft.playerId) != null) {
      return;
    }
    final wait = _draftWait;
    final own = _ownEnd(round, draft.playerId);
    final end = wait == null || (own != null && own < wait.endMicros)
        ? own
        : wait.endMicros;
    final time = draft.hostTimestampMicros;
    if ((wait == null && !round.status.acceptsInput) ||
        (end != null &&
            wait == null &&
            _now() >= end + expiryGrace.inMicroseconds) ||
        (end != null && time >= end) ||
        time < round.startedAtHostMicros! ||
        // A clock that runs ahead must not push a draft behind the others.
        time > _now() + 250000) {
      return;
    }
    final previous = draftOf(draft.playerId);
    if (previous != null && previous.hostTimestampMicros > time) return;
    final content = draft.content;
    if (content != null && !_draftCounts(game, content)) return;
    _drafts[draft.playerId] = draft;
    _draftChanges.add(draft.playerId);
  }

  /// Whether [content] would count if the answers closed now.
  bool _draftCounts(GameState game, AnswerSubmission content) =>
      content.questionId == game.round.question?.id &&
      // Biggest Snowflake compares complete answers only.
      (game.round.snowflake != null
          ? game.round.question!.supportsDrafts &&
                game.round.question!.accepts(content)
          : game.round.question!.acceptsDraft(content));

  /// Whether somebody who may answer did not, so that a draft could count.
  bool _draftsMayCount(GameState game) {
    final round = game.round;
    if (!round.status.acceptsInput ||
        !(round.question?.supportsDrafts ?? false) ||
        (game.poker?.betting ?? false)) {
      return false;
    }
    return game.players.values.any((player) {
      if (_rejectParticipant(round, player.id) != null) return false;
      final teamId = game.sharedAnswerTeamOf(player.id);
      return teamId == null
          ? !round.answers.containsKey(player.id)
          : game.teamAnswerOf(teamId) == null;
    });
  }

  /// Closes the answers at [endMicros] and, when drafts may count, waits a
  /// moment for those under way. [resume] then goes on; returns whether it
  /// was postponed.
  bool _waitsForDrafts(
    GameState game,
    int endMicros,
    QuizEngineEvent resume,
    Emitter<QuizEngineState> emit,
  ) {
    if (_draftWait case final wait?
        when wait.late && game.round.question is! BuzzerQuestion) {
      // Late answers are still being checked: this goes on afterwards.
      _draftWait = wait.then(resume);
      return true;
    }
    if (draftGrace <= Duration.zero ||
        _draftWait != null ||
        !_draftsMayCount(game)) {
      return false;
    }
    final round = game.round;
    _draftWait = _DraftWait(
      questionId: round.question!.id,
      startedAt: round.startedAtHostMicros!,
      endMicros: endMicros,
      resume: resume,
    );
    emit(
      _publish(
        game.copyWith(round: round.copyWith(status: RoundStatus.locked)),
      ),
    );
    _endWaitAfter(draftGrace, round);
    return true;
  }

  /// Whether a press or an answer from before the time limit may still be
  /// under way: somebody connected who may answer did not.
  bool _lateMayArrive(GameState game) {
    final round = game.round;
    final buzzer = round.question is BuzzerQuestion;
    return game.players.values.any((player) {
      if (!player.isConnected || _rejectParticipant(round, player.id) != null) {
        return false;
      }
      if (buzzer) {
        return !round.buzzerAnswerCorrect &&
            !round.lockedOutPlayerIds.contains(player.id) &&
            round.rankOf(player.id) < 0;
      }
      final teamId = game.sharedAnswerTeamOf(player.id);
      return teamId == null
          ? !round.answers.containsKey(player.id)
          : game.teamAnswerOf(teamId) == null;
    });
  }

  /// Closes a round whose time ended at [endMicros] and waits for what was
  /// given before and is still under way: answers, presses and drafts in one
  /// wait. Returns whether it waits.
  bool _waitsForLate(
    GameState game,
    int endMicros,
    QuizEngineEvent resume,
    Emitter<QuizEngineState> emit,
  ) {
    final round = game.round;
    // A first press is in: its own short wait for slower devices goes on.
    final pressed =
        round.nextCandidate != null && (_graceTimer?.isActive ?? false);
    if (!pressed && round.nextCandidate != null) return false;
    var micros = _lateMayArrive(game)
        ? math.min(0, endMicros - _now()) + expiryGrace.inMicroseconds
        : 0;
    if (_draftsMayCount(game)) {
      micros = math.max(micros, draftGrace.inMicroseconds);
    }
    if (!pressed && micros <= 0) return false;
    _draftWait = _DraftWait(
      questionId: round.question!.id,
      startedAt: round.startedAtHostMicros!,
      endMicros: endMicros,
      resume: resume,
      late: true,
    );
    emit(
      _publish(
        game.copyWith(round: round.copyWith(status: RoundStatus.locked)),
      ),
    );
    if (!pressed) _endWaitAfter(Duration(microseconds: micros), round);
    return true;
  }

  void _endWaitAfter(Duration duration, RoundState round) {
    final event = AdoptDraftsEvent(
      round.question!.id,
      round.startedAtHostMicros!,
    );
    _draftTimer = _createTimer(duration, () {
      if (!isClosed) add(event);
    });
  }

  /// Takes over the drafts of a round that closed at [endMicros], or earlier
  /// when it was waiting for drafts.
  GameState _settleDrafts(GameState game, int endMicros) {
    final wait = _draftWait;
    _draftTimer?.cancel();
    _draftWait = null;
    if (wait != null) return _withAdoptedDrafts(game, wait.endMicros);
    return _draftsMayCount(game) ? _withAdoptedDrafts(game, endMicros) : game;
  }

  void _onAdoptDrafts(AdoptDraftsEvent event, Emitter<QuizEngineState> emit) {
    final wait = _draftWait;
    final round = state.game.round;
    if (wait == null ||
        wait.questionId != event.questionId ||
        wait.startedAt != event.startedAt ||
        round.question?.id != wait.questionId ||
        round.startedAtHostMicros != wait.startedAt) {
      return;
    }
    final game = _settleDrafts(state.game, wait.endMicros);
    if (game.round.manualGrading &&
        (game.round.pendingGradeCount > 0 ||
            game.round.answerVerdicts.isEmpty)) {
      emit(
        _publish(game, notice: 'Antworten sind geschlossen. Bitte bewerten.'),
      );
      return;
    }
    switch (wait.resume) {
      case ExpireRoundEvent():
        _expire(game, emit);
      case EndRoundEvent():
        _endRound(game, emit);
      default:
        _revealRound(game, emit);
    }
  }

  /// Counts the last draft of every team (or player) without a sent answer,
  /// as if it had been given exactly when the answers closed.
  GameState _withAdoptedDrafts(GameState game, int endMicros) {
    final round = game.round;
    final question = round.question!;
    final best = <String, AnswerDraft>{};
    for (final draft in _drafts.values) {
      final content = draft.content;
      final player = game.players[draft.playerId];
      if (content == null ||
          player == null ||
          !QuizEngineBloc._belongsToRound(draft, round) ||
          draft.hostTimestampMicros >= endMicros ||
          !_draftCounts(game, content) ||
          _rejectParticipant(round, player.id) != null) {
        continue;
      }
      final teamId = game.sharedAnswerTeamOf(player.id);
      if (teamId == null
          ? round.answers.containsKey(player.id)
          : game.teamAnswerOf(teamId) != null) {
        continue;
      }
      final key = teamId == null ? 'player:${player.id}' : 'team:$teamId';
      final previous = best[key];
      if (previous == null || compareDraftOrder(draft, previous) > 0) {
        best[key] = draft;
      }
    }
    if (best.isEmpty) return game;
    final elapsed = round.timerElapsedAt(endMicros).inMicroseconds;
    final limit = question.timeLimit.inMicroseconds;
    return game.copyWith(
      round: round.copyWith(
        answers: {
          ...round.answers,
          for (final draft in best.values)
            draft.playerId: AnswerSubmission.fromJson({
              ...draft.content!.toJson(),
              'playerId': draft.playerId,
              'clientTimestampMicros': endMicros,
              'clockOffsetMicros': 0,
              'hostTimestampMicros': endMicros,
            }),
        },
        // Without a time bonus.
        acceptedElapsedMicros: {
          ...round.acceptedElapsedMicros,
          for (final draft in best.values)
            draft.playerId: elapsed < limit ? limit : elapsed,
        },
        adoptedPlayerIds: {
          ...round.adoptedPlayerIds,
          for (final draft in best.values) draft.playerId,
        },
      ),
    );
  }
}
