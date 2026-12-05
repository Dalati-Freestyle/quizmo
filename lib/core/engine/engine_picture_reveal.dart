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
    final key =
        '${picture.id}|${reveal.mode.name}|${reveal.steps}|${question.id}';
    final known = _stagesByPicture[key];
    if (known != null) return known;
    return _stagesByPicture[key] = pictureStages(
      picture,
      reveal,
      seed: question.id,
    );
  }

  GameState _withPictureStages(GameState game) {
    final round = game.round;
    final question = round.question;
    if (question?.pictureReveal == null) {
      return round.revealStages.isEmpty
          ? game
          : game.copyWith(round: round.copyWith(revealStages: const []));
    }
    // Cached per question, so this is cheap; it also replaces stages left
    // from an earlier question.
    final stages = _stagesFor(question);
    return identical(stages, round.revealStages)
        ? game
        : game.copyWith(round: round.copyWith(revealStages: stages));
  }
}
