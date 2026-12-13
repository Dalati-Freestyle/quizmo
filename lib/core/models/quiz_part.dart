/// The parts of a quiz a validation message or a quality finding points to.
///
/// Sealed, so every view that leads the host to "the affected place" has to
/// decide where a newly added part is edited.
library;

import 'package:equatable/equatable.dart';

/// Where in a quiz something was found.
sealed class QuizPart extends Equatable {
  /// Const constructor for the sealed hierarchy.
  const QuizPart();

  @override
  List<Object?> get props => const [];
}

/// Name, description, category and the other general data of the quiz.
final class QuizDetailsPart extends QuizPart {
  /// Creates the reference.
  const QuizDetailsPart();
}

/// The rules of the quiz format: chips, lives, the Jeopardy board, the sets
/// and times of a Meme-Party.
final class QuizFormatPart extends QuizPart {
  /// Creates the reference.
  const QuizFormatPart();
}

/// The predefined teams.
final class QuizTeamsPart extends QuizPart {
  /// Creates the reference.
  const QuizTeamsPart();
}

/// The question bank as a whole (e.g. "there is no question yet").
final class QuizQuestionsPart extends QuizPart {
  /// Creates the reference.
  const QuizQuestionsPart();
}

/// One question.
final class QuizQuestionPart extends QuizPart {
  /// Creates the reference to the question [questionId].
  const QuizQuestionPart(this.questionId);

  /// Id of the question.
  final String questionId;

  @override
  List<Object?> get props => [questionId];
}

/// The interstitial slides, or one of them.
final class QuizSlidesPart extends QuizPart {
  /// Creates the reference; [slideId] names one slide.
  const QuizSlidesPart([this.slideId]);

  /// Id of the slide, `null` for the slides as a whole.
  final String? slideId;

  @override
  List<Object?> get props => [slideId];
}

/// The jokers, or one of them.
final class QuizJokersPart extends QuizPart {
  /// Creates the reference; [jokerId] names one joker.
  const QuizJokersPart([this.jokerId]);

  /// Id of the joker, `null` for the jokers as a whole.
  final String? jokerId;

  @override
  List<Object?> get props => [jokerId];
}

/// Logo, colours and font.
final class QuizDesignPart extends QuizPart {
  /// Creates the reference.
  const QuizDesignPart();
}

/// One violation found by `Quiz.validationIssues`: the message of
/// `Quiz.validationErrors` together with the part it concerns.
final class QuizIssue extends Equatable {
  /// Creates an issue.
  const QuizIssue(this.part, this.message);

  /// The affected part of the quiz.
  final QuizPart part;

  /// The validation message.
  final String message;

  @override
  List<Object?> get props => [part, message];
}
