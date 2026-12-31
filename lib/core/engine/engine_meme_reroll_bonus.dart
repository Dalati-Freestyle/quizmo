part of 'quiz_engine_bloc.dart';

/// The bonus for drawing seldom, settled with the round.
extension _MemeRerollBonusRules on QuizEngineBloc {
  /// The host switches the bonus on or off, for the next round: whoever draws
  /// again has to know before what it costs.
  void _onSetMemeRerollBonus(
    SetMemeRerollBonusEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    final meme = state.game.meme;
    if (meme == null) return;
    if (!meme.mayChangeRerollBonus) {
      emit(state.copyWith(notice: 'Der Bonus lässt sich gerade nicht ändern.'));
      return;
    }
    if (event.points < 1 || event.points > MemeRerollBonus.maxPoints) {
      emit(state.copyWith(notice: 'Bonus fürs erste Bild: 1 bis 1000 Punkte.'));
      return;
    }
    if (meme.playsRerollBonus == event.plays &&
        meme.rerollBonusPoints == event.points) {
      return;
    }
    emit(
      _publish(
        _withMeme(
          state.game,
          meme.copyWith(
            playsRerollBonus: event.plays,
            rerollBonusPoints: event.points,
          ),
        ),
      ),
    );
  }

  /// The bonus of [author], `null` for none: somebody has to like the meme
  /// (a Meme Buddy does), so handing in anything at all is not worth it.
  /// Nothing for whom the host removed.
  MemeRerollBonus? _memeRerollBonus(
    GameState game,
    MemeState meme,
    String author,
    MemeTally tally,
  ) {
    final points = meme.rerollBonusOf(author);
    if (points == 0 ||
        tally.likes + tally.buddies == 0 ||
        !game.players.containsKey(author)) {
      return null;
    }
    return MemeRerollBonus(
      rerolls: meme.rerollsUsed[author] ?? 0,
      points: points,
    );
  }

  /// [scores] with the bonuses in [results], beside the points of the memes.
  ScoreState _withRerollBonuses(
    ScoreState scores,
    MemeState meme,
    List<MemeResult> results,
    int atHostMicros,
  ) {
    var next = scores;
    for (final result in results) {
      if (result.rerollBonus case final bonus?) {
        next = next.apply(
          playerId: result.authorId,
          questionId: memeRerollBonusScoreId(meme.round),
          delta: ScoreDelta(
            bonus.points,
            reason: 'Bonus fürs Bild, Runde ${meme.round}',
          ),
          atHostMicros: atHostMicros,
        );
      }
    }
    return next;
  }
}
