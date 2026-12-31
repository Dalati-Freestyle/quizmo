part of 'quiz_engine_bloc.dart';

/// Step by step picture reveal (#100): the hidden stages of the picture are
/// computed once per question; the round carries their references.
extension _PictureRevealRules on QuizEngineBloc {
  /// References of the hidden stages of [question]'s picture (empty without
  /// a reveal or with a picture that cannot be decoded).
  List<MediaAsset> _stagesFor(Question? question) {
    final reveal = question?.pictureReveal;
    final picture = question?.ownPicture?.asset;
    if (question == null || reveal == null || picture == null) return const [];
    final key = _stagesKey(question, picture, reveal);
    final known = _stagesByPicture[key];
    if (known != null) return known;
    return _stagesByPicture[key] = pictureStages(
      picture,
      reveal,
      seed: question.id,
    );
  }

  static String _stagesKey(
    Question question,
    MediaAsset picture,
    PictureReveal reveal,
  ) => '${picture.id}|${reveal.mode.name}|${reveal.steps}|${question.id}';

  /// Computes the stages of the coming question in the background (#216):
  /// decoding a photo at the start of the question stopped the whole host.
  /// A board may continue with any of its questions, so there it takes all,
  /// one after the other.
  void _prepareStages(GameState game) {
    if (_preparingStages) return;
    var open = game.questionBank.where(
      (question) =>
          question.id != game.round.question?.id &&
          !game.completedQuestionIds.contains(question.id),
    );
    if (game.jeopardy == null) open = open.take(1);
    for (final question in open) {
      final reveal = question.pictureReveal;
      final picture = question.ownPicture?.asset;
      if (reveal == null || picture?.bytes == null) continue;
      final key = _stagesKey(question, picture!, reveal);
      if (_stagesByPicture.containsKey(key)) continue;
      _preparingStages = true;
      unawaited(
        _computeStages(picture, reveal, question.id)
            .then<void>(
              // Started in the meantime: what the room already sees stays.
              (stages) => _stagesByPicture.putIfAbsent(key, () => stages),
              // Then the question computes them itself when it starts.
              onError: (Object _) => _stagesByPicture.remove(key),
            )
            .whenComplete(() {
              _preparingStages = false;
              if (!isClosed && _stagesByPicture.containsKey(key)) {
                _prepareStages(state.game);
              }
            }),
      );
      return;
    }
  }

  // Of its own, so that the background job takes nothing else along.
  static Future<List<MediaAsset>> _computeStages(
    MediaAsset picture,
    PictureReveal reveal,
    String seed,
  ) => runInBackground(() => pictureStages(picture, reveal, seed: seed));

  GameState _withPictureStages(GameState game) {
    final round = game.round;
    final question = round.question;
    if (question?.pictureReveal == null) {
      _prepareStages(game);
      return round.revealStages.isEmpty
          ? game
          : game.copyWith(round: round.copyWith(revealStages: const []));
    }
    // Cached per question, so this is cheap; it also replaces stages left
    // from an earlier question.
    final stages = _stagesFor(question);
    _prepareStages(game);
    return identical(stages, round.revealStages)
        ? game
        : game.copyWith(round: round.copyWith(revealStages: stages));
  }
}
