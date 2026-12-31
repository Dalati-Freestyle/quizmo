part of 'quiz_engine_bloc.dart';

/// "Wer war's?": who made the meme on stage? Guessed while it is rated,
/// settled with the round.
extension _MemeGuessRules on QuizEngineBloc {
  /// The host switches the guessing on or off, for the next vote: a vote on
  /// stage ends the way it began.
  void _onSetMemeGuess(SetMemeGuessEvent event, Emitter<QuizEngineState> emit) {
    final meme = state.game.meme;
    if (meme == null) return;
    if (!meme.mayChangeGuess) {
      emit(state.copyWith(notice: 'Das Raten lässt sich gerade nicht ändern.'));
      return;
    }
    if (event.points < 0 || event.points > MemeGuessResult.maxPoints) {
      emit(state.copyWith(notice: 'Punkte für richtige Tipps: 0 bis 1000.'));
      return;
    }
    if (meme.playsGuess == event.plays && meme.guessPoints == event.points) {
      return;
    }
    emit(
      _publish(
        _withMeme(
          state.game,
          meme.copyWith(playsGuess: event.plays, guessPoints: event.points),
        ),
      ),
    );
  }

  void _onGuessMemeAuthor(
    GuessMemeAuthorEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    final game = state.game;
    final meme = game.meme;
    final author = meme?.currentAuthorId;
    if (meme == null ||
        author == null ||
        !meme.guessesAuthors ||
        event.votingIndex != meme.votingIndex ||
        author == event.playerId ||
        !meme.assignments.containsKey(event.playerId) ||
        event.authorId == event.playerId ||
        (event.authorId.isNotEmpty &&
            !meme.assignments.containsKey(event.authorId))) {
      emit(state.copyWith(notice: 'Dieser Tipp zählt nicht.'));
      return;
    }
    final next = meme.copyWith(
      guesses: {
        ...meme.guesses,
        author: {...?meme.guesses[author], event.playerId: event.authorId},
      },
    );
    emit(_publish(_withMeme(game, _memeAfterVote(game, next))));
  }

  /// Who guessed the meme of [author], `null` in a round without guesses.
  /// Whom the host removed meanwhile knew nothing.
  MemeGuessResult? _memeGuessResult(
    GameState game,
    MemeState meme,
    String author,
  ) => meme.guessesAuthors
      ? MemeGuessResult(
          right: [
            for (final MapEntry(key: player, value: guess)
                in (meme.guesses[author] ?? const <String, String>{}).entries)
              if (guess == author && game.players.containsKey(player)) player,
          ],
          points: meme.guessPoints,
        )
      : null;

  /// [scores] with the points of the right guesses in [results], one booking
  /// per player and round.
  ScoreState _withGuessPoints(
    ScoreState scores,
    MemeState meme,
    List<MemeResult> results,
    int atHostMicros,
  ) {
    final points = <String, int>{};
    for (final result in results) {
      for (final player in result.guess?.right ?? const <String>[]) {
        points[player] = (points[player] ?? 0) + result.guess!.points;
      }
    }
    var next = scores;
    for (final MapEntry(key: player, :value) in points.entries) {
      next = next.apply(
        playerId: player,
        questionId: memeGuessScoreId(meme.round),
        delta: ScoreDelta(value, reason: "Wer war's? Runde ${meme.round}"),
        atHostMicros: atHostMicros,
      );
    }
    return next;
  }
}
