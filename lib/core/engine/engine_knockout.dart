part of 'quiz_engine_bloc.dart';

/// Knock-out (#102): lives are settled once per question at the reveal.
extension _KnockoutRules on QuizEngineBloc {
  /// [game] with the lives of the question on stage settled. Participants
  /// that answered correctly (any accuracy above 0, or a correct buzzer
  /// attempt) keep their lives. When everybody is expected to answer, every
  /// other participant loses one; otherwise (buzzer) only wrong attempts do.
  GameState _settleKnockout(GameState game) {
    final knockout = game.knockout;
    final round = game.round;
    final question = round.question;
    final started = round.startedAtHostMicros;
    if (knockout == null || question == null || started == null) return game;
    final correct = <String>{};
    final wrong = <String>{};
    for (final answer in round.answers.values) {
      final id = game.participantId(game.players[answer.playerId]);
      if (id == null) continue;
      ((round.accuracyFor(answer) ?? 0) > 0 ? correct : wrong).add(id);
    }
    for (final MapEntry(key: playerId, value: verdict)
        in round.buzzerVerdicts.entries) {
      final id = game.participantId(game.players[playerId]);
      if (id == null) continue;
      (verdict > 0 ? correct : wrong).add(id);
    }
    final ids = game.participantIds;
    final missed = question.answeredByEveryone
        ? {
            for (final id in ids)
              if (!correct.contains(id)) id,
          }
        : wrong.difference(correct);
    return game.copyWith(
      knockout: knockout.settle(
        round: started,
        ids: ids,
        missed: missed,
        question: _playedQuestionNumber(game),
      ),
    );
  }

  void _onAdjustLives(AdjustLivesEvent event, Emitter<QuizEngineState> emit) {
    final game = state.game;
    final knockout = game.knockout;
    if (knockout == null ||
        game.recoveryPaused ||
        game.round.status.acceptsInput ||
        !game.participantIds.contains(event.participantId) ||
        event.delta == 0) {
      emit(
        state.copyWith(
          notice: 'Die Leben können gerade nicht geändert werden.',
        ),
      );
      return;
    }
    emit(
      _publish(
        game.copyWith(
          knockout: knockout.adjust(
            event.participantId,
            event.delta,
            question: _playedQuestionNumber(game),
          ),
        ),
        notice: 'Leben geändert.',
      ),
    );
  }
}
