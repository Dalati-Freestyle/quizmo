part of 'quiz_engine_bloc.dart';

/// Manual score corrections and their undo.
extension _CorrectionRules on QuizEngineBloc {
  void _onCorrectScore(CorrectScoreEvent event, Emitter<QuizEngineState> emit) {
    final game = state.game;
    final poker = game.poker;
    final bound = event.questionId != null || event.roundStartedAt != null;
    var player = event.playerId == null ? null : game.players[event.playerId];
    var team = event.teamId == null ? null : game.teams[event.teamId];
    // With teams, players have no points of their own: a free change for a
    // player is booked on the player's team.
    final playerTeam = game.teams[player?.teamId];
    if (!bound &&
        event.teamId == null &&
        (game.mode is TeamMode || poker != null) &&
        playerTeam != null) {
      team = playerTeam;
      player = null;
    }
    if (game.recoveryPaused ||
        event.requestId.isEmpty ||
        event.delta == 0 ||
        (event.playerId == null) == (event.teamId == null) ||
        (player == null && team == null) ||
        (team != null && game.mode is! TeamMode && poker == null) ||
        (bound &&
            (game.round.question?.id != event.questionId ||
                game.round.startedAtHostMicros != event.roundStartedAt)) ||
        (poker != null &&
            !poker.chips.containsKey(team?.id ?? player?.teamId))) {
      emit(state.copyWith(notice: 'Diese Korrektur ist nicht zulässig.'));
      return;
    }
    final reason = event.reason.trim();
    if (reason.isEmpty) {
      emit(state.copyWith(notice: 'Bitte eine Begründung angeben.'));
      return;
    }
    final id = 'score-${event.requestId}';
    if (game.corrections.any((entry) => entry.id == id)) {
      emit(state.copyWith(notice: 'Diese Korrektur wurde bereits angewendet.'));
      return;
    }
    final teamId = team?.id ?? (game.mode is TeamMode ? player!.teamId : null);
    final previous = poker != null
        ? poker.chips[team?.id ?? player!.teamId]!
        : team != null
        ? game.teamScores[team.id] ?? 0
        : game.scores.scoreOf(player!.id);
    final next = previous + event.delta;
    if (poker != null && next < 0) {
      emit(
        state.copyWith(notice: 'Die Korrektur würde negative Chips erzeugen.'),
      );
      return;
    }
    final entry = ManualCorrection(
      id: id,
      kind: poker == null ? CorrectionKind.points : CorrectionKind.chips,
      questionId: event.questionId,
      roundStartedAt: event.roundStartedAt,
      playerId: player?.id ?? '',
      teamId: poker != null ? team?.id ?? player!.teamId : teamId,
      participantName: team != null
          ? team.name
          : game.mode is TeamMode
          ? '${game.teams[player!.teamId]?.name ?? player.teamId} / ${player.name}'
          : player!.name,
      beforeValue: previous,
      afterValue: next,
      atHostMicros: _now(),
      reason: reason,
      scoreDeltas: poker == null && player != null
          ? {player.id: event.delta}
          : const {},
      teamDeltas: poker == null && team != null
          ? {team.id: event.delta}
          : const {},
      chipDeltas: poker == null
          ? const {}
          : {(team?.id ?? player!.teamId)!: event.delta},
      beforeEliminations: {
        if (next > 0)
          for (final entry in {...?poker?.eliminations}.entries)
            if (entry.key == (team?.id ?? player!.teamId))
              entry.key: entry.value,
      },
    );
    emit(
      _publish(
        _applyCorrectionDeltas(
          game,
          entry,
        ).copyWith(corrections: [...game.corrections, entry]),
      ),
    );
  }

  void _onUndoCorrection(
    UndoCorrectionEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    final game = state.game;
    final entry = game.corrections
        .where((e) => e.id == event.correctionId)
        .firstOrNull;
    final error = entry == null
        ? 'Unbekannte Korrektur.'
        : correctionUndoError(entry);
    if (error != null) {
      emit(state.copyWith(notice: error));
      return;
    }
    final original = entry!;
    final inverse = ManualCorrection(
      id: 'undo-${original.id}',
      kind: original.kind,
      questionId: original.questionId,
      roundStartedAt: original.roundStartedAt,
      playerId: original.playerId,
      teamId: original.teamId,
      participantName: original.participantName,
      beforeValue: switch (original.kind) {
        CorrectionKind.points when original.targetsTeam =>
          game.teamScores[original.teamId] ?? 0,
        CorrectionKind.points => game.scores.scoreOf(original.playerId),
        CorrectionKind.chips => game.poker!.chips[original.teamId]!,
        _ => original.afterValue,
      },
      afterValue: switch (original.kind) {
        CorrectionKind.points when original.targetsTeam =>
          (game.teamScores[original.teamId] ?? 0) -
              original.teamDeltas[original.teamId]!,
        CorrectionKind.points =>
          game.scores.scoreOf(original.playerId) -
              original.scoreDeltas[original.playerId]!,
        CorrectionKind.chips =>
          game.poker!.chips[original.teamId]! -
              original.chipDeltas[original.teamId]!,
        _ => original.beforeValue,
      },
      atHostMicros: _now(),
      reason: event.reason,
      reversesId: original.id,
      scoreDeltas: original.scoreDeltas.map(
        (id, delta) => MapEntry(id, -delta),
      ),
      chipDeltas: original.chipDeltas.map((id, delta) => MapEntry(id, -delta)),
      teamDeltas: original.teamDeltas.map((id, delta) => MapEntry(id, -delta)),
    );
    var updated = _applyCorrectionDeltas(
      game,
      inverse,
      restored: _formerEliminations(game, original),
    );
    if (original.kind == CorrectionKind.answer) {
      final verdicts = {...game.round.answerVerdicts}
        ..remove(original.playerId);
      if (original.beforeValue != null) {
        verdicts[original.playerId] = original.beforeValue!;
      }
      // A spoken answer exists only through its verdict.
      final dropSpoken =
          original.beforeValue == null &&
          game.round.answers[original.playerId] is VerbalAnswer;
      updated = updated.copyWith(
        round: game.round.copyWith(
          answerVerdicts: verdicts,
          answers: dropSpoken
              ? ({...game.round.answers}..remove(original.playerId))
              : null,
          acceptedElapsedMicros: dropSpoken
              ? ({...game.round.acceptedElapsedMicros}
                  ..remove(original.playerId))
              : null,
        ),
      );
    } else if (original.kind == CorrectionKind.buzzer) {
      _graceTimer?.cancel();
      final completed = {...game.completedQuestionIds};
      if (!original.wasCompleted) completed.remove(original.questionId);
      updated = updated.copyWith(
        round: original.beforeRound!,
        jeopardy: original.beforeJeopardy,
        isFinished: original.beforeFinished,
        completedQuestionIds: completed,
        reportRounds: game.reportRounds
            .where(
              (r) =>
                  r.round.question?.id != original.questionId ||
                  r.round.startedAtHostMicros !=
                      original.afterRound?.startedAtHostMicros ||
                  r.isSteal != (original.afterJeopardy?.isStealRound ?? false),
            )
            .toList(),
        roundHistory: game.roundHistory
            .where(
              (r) =>
                  r.question?.id != original.questionId ||
                  r.startedAtHostMicros != original.roundStartedAt,
            )
            .toList(),
        poker: original.beforePoker?.copyWith(chips: updated.poker?.chips),
        knockout: original.beforeKnockout ?? game.knockout,
      );
    }
    emit(
      _publish(
        updated.copyWith(corrections: [...game.corrections, inverse]),
        notice: 'Korrektur als Gegenkorrektur zurückgenommen.',
      ),
    );
  }

  /// When the teams of [original] had gone out before corrections that are all
  /// undone together with [original] brought them back.
  Map<String, int> _formerEliminations(
    GameState game,
    ManualCorrection original,
  ) {
    final reversed = {
      original.id,
      for (final entry in game.corrections) ?entry.reversesId,
    };
    return {
      for (final entry in game.corrections)
        if (reversed.contains(entry.id))
          for (final moment in entry.beforeEliminations.entries)
            if (original.chipDeltas.containsKey(moment.key))
              moment.key: moment.value,
    };
  }

  GameState _applyCorrectionDeltas(
    GameState game,
    ManualCorrection entry, {
    Map<String, int> restored = const {},
  }) {
    var scores = game.scores;
    for (final delta in entry.scoreDeltas.entries) {
      scores = scores.apply(
        playerId: delta.key,
        questionId: entry.questionId ?? '',
        delta: ScoreDelta(delta.value, reason: 'Manual correction'),
        atHostMicros: entry.atHostMicros,
      );
    }
    for (final delta in entry.teamDeltas.entries) {
      scores = scores.applyToTeam(
        teamId: delta.key,
        questionId: entry.questionId ?? '',
        delta: ScoreDelta(delta.value, reason: 'Manual correction'),
        atHostMicros: entry.atHostMicros,
      );
    }
    var poker = game.poker;
    if (poker != null && entry.chipDeltas.isNotEmpty) {
      poker = poker
          .copyWith(
            chips: {
              ...poker.chips,
              for (final delta in entry.chipDeltas.entries)
                delta.key: poker.chips[delta.key]! + delta.value,
            },
          )
          .withReturnedTeams();
      poker = poker.copyWith(
        eliminations: {
          ...poker.eliminations,
          for (final moment in restored.entries)
            if (poker.ownedBy(moment.key) == 0) moment.key: moment.value,
        },
      );
      // While a question runs, its settlement decides who goes out.
      if (game.round.question == null ||
          game.round.status == RoundStatus.revealed) {
        poker = poker.withEliminations(
          game.reportRounds.length,
          teamIds: entry.chipDeltas.keys,
        );
      }
    }
    return game.copyWith(scores: scores, poker: poker);
  }
}
