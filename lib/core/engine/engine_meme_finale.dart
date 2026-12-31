part of 'quiz_engine_bloc.dart';

/// The finale of a Meme-Party (#245): the best meme of every player once
/// more, one favourite each, the winner is the "Meme des Abends".
extension _MemeFinaleRules on QuizEngineBloc {
  /// The host switches the finale on or off, until it starts.
  void _onSetMemeFinale(
    SetMemeFinaleEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    final meme = state.game.meme;
    if (meme == null) return;
    if (meme.finale != null || meme.phase == MemePhase.finished) {
      emit(state.copyWith(notice: 'Das Finale lässt sich nicht mehr ändern.'));
      return;
    }
    if (event.points < 0 || event.points > MemeFinale.maxPoints) {
      emit(state.copyWith(notice: 'Punkte im Finale: 0 bis 1000.'));
      return;
    }
    if (meme.playsFinale == event.plays && meme.finalePoints == event.points) {
      return;
    }
    emit(
      _publish(
        _withMeme(
          state.game,
          meme.copyWith(playsFinale: event.plays, finalePoints: event.points),
        ),
      ),
    );
  }

  /// [game] with the finale of [memes] on stage, in a random order.
  GameState _startMemeFinale(
    GameState game,
    MemeState meme,
    List<MemeFinalist> memes,
  ) => _finaleStep(
    game,
    meme.copyWith(finale: MemeFinale(memes: [...memes]..shuffle(_memeRandom))),
    0,
  );

  /// [game] with step [step] of the finale on stage: a meme, or the vote.
  GameState _finaleStep(GameState game, MemeState meme, int step) {
    final finale = meme.finale!;
    final next = meme.copyWith(
      phase: step < finale.memes.length
          ? MemePhase.finaleShow
          : MemePhase.finaleVote,
      finale: finale.copyWith(step: step),
      votesCompleteAtMicros: null,
      phaseStartedAtMicros: _now(),
    );
    return _withMeme(
      game,
      next.copyWith(deadlineMicros: _memeDeadline(next, next.phase)),
    );
  }

  void _onNextMemeFinale(
    NextMemeFinaleEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    final meme = state.game.meme;
    if (meme == null ||
        (meme.phase != MemePhase.finaleShow &&
            meme.phase != MemePhase.finaleVote) ||
        (event.step != null && event.step != meme.finale?.step)) {
      return;
    }
    emit(_publish(_nextFinaleStep(state.game, meme)));
  }

  GameState _nextFinaleStep(GameState game, MemeState meme) =>
      meme.phase == MemePhase.finaleVote
      ? _finishMemeFinale(game, meme)
      : _finaleStep(game, meme, meme.finale!.step + 1);

  void _onVoteMemeFinale(
    VoteMemeFinaleEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    final game = state.game;
    final meme = game.meme;
    final finale = meme?.finale;
    if (meme == null ||
        finale == null ||
        meme.phase != MemePhase.finaleVote ||
        !game.players.containsKey(event.playerId) ||
        event.authorId == event.playerId ||
        !finale.memes.any((other) => other.authorId == event.authorId)) {
      emit(state.copyWith(notice: 'Diese Stimme zählt nicht.'));
      return;
    }
    final next = meme.copyWith(
      finale: finale.copyWith(
        votes: {...finale.votes, event.playerId: event.authorId},
      ),
    );
    emit(_publish(_withMeme(game, _finaleAfterVote(game, next))));
  }

  /// Everybody picked: the same short pause as after a rating, in which a
  /// choice can still be changed.
  MemeState _finaleAfterVote(GameState game, MemeState meme) =>
      !meme.votesComplete && memeFinaleWaitsFor(game, meme).isEmpty
      ? _memeVotesComplete(meme)
      : meme;

  /// A player was removed or merged: their meme leaves the finale, whoever
  /// picked it picks again, and nobody waits for them any more.
  GameState _finaleAfterRemoval(GameState game, MemeState meme) {
    final before = meme.finale!;
    final finale = before.keeping(game.players.keys.toSet());
    final next = identical(finale, before)
        ? meme
        : meme.copyWith(finale: finale);
    if (meme.phase == MemePhase.finaleShow) {
      final onStage = before.memes.elementAtOrNull(before.step);
      return onStage != null &&
              finale.memes.elementAtOrNull(finale.step) == onStage
          ? (identical(next, meme) ? game : _withMeme(game, next))
          // Their meme was on stage: the next one, or the vote.
          : _finaleStep(game, next, finale.step);
    }
    final after = _finaleAfterVote(game, next);
    return identical(after, meme) ? game : _withMeme(game, after);
  }

  /// Counts the votes. The winners share the title; with points switched on
  /// each of them gets all of them.
  GameState _finishMemeFinale(GameState game, MemeState meme) {
    final finale = meme.finale!;
    final settled = finale.copyWith(
      tally: {
        for (final finalist in finale.memes)
          finalist.authorId: finale.votes.values
              .where((author) => author == finalist.authorId)
              .length,
      },
      points: meme.finalePoints,
    );
    var scores = game.scores;
    if (settled.points > 0) {
      for (final winner in settled.winners) {
        scores = scores.apply(
          playerId: winner,
          questionId: memeFinaleScoreId,
          delta: ScoreDelta(settled.points, reason: 'Meme des Abends'),
          atHostMicros: _now(),
        );
      }
    }
    return game.copyWith(
      scores: scores,
      meme: meme.copyWith(
        phase: MemePhase.finaleResult,
        finale: settled,
        deadlineMicros: null,
        votesCompleteAtMicros: null,
        phaseStartedAtMicros: _now(),
      ),
    );
  }
}
