/// How a question fared in played games (#104): kept per pool entry, fed
/// automatically after every finished game. No player names are stored.
library;

import 'package:equatable/equatable.dart';

import 'json.dart';

/// Difficulty suggested by a hit rate (never applied automatically).
enum SuggestedDifficulty { easy, medium, hard }

final class QuestionStats extends Equatable {
  const QuestionStats({
    this.games = 0,
    this.answers = 0,
    this.accuracySum = 0,
    this.correct = 0,
    this.timedAnswers = 0,
    this.elapsedMicrosSum = 0,
    this.wrongAnswers = const {},
    this.unscored = 0,
    this.thumbsUp = 0,
    this.thumbsDown = 0,
  });

  factory QuestionStats.fromJson(JsonMap json) => QuestionStats(
    games: json.readIntOrNull('games') ?? 0,
    answers: json.readIntOrNull('answers') ?? 0,
    accuracySum: (json['accuracySum'] as num?)?.toDouble() ?? 0,
    correct: json.readIntOrNull('correct') ?? 0,
    timedAnswers: json.readIntOrNull('timedAnswers') ?? 0,
    elapsedMicrosSum: json.readIntOrNull('elapsedMicrosSum') ?? 0,
    wrongAnswers: json['wrongAnswers'] == null
        ? const {}
        : json.readIntMap('wrongAnswers'),
    unscored: json.readIntOrNull('unscored') ?? 0,
    thumbsUp: json.readIntOrNull('thumbsUp') ?? 0,
    thumbsDown: json.readIntOrNull('thumbsDown') ?? 0,
  );

  /// Most wrong answers kept per question.
  static const maxWrongAnswers = 5;

  /// Answers needed before a difficulty is suggested.
  static const minAnswersForSuggestion = 5;

  /// Games the question was played in.
  final int games;

  /// Scored answers (team answers count once).
  final int answers;

  /// Sum of the accuracies of [answers] (1 = fully right).
  final double accuracySum;

  /// Fully right answers.
  final int correct;

  /// Answers with a known answer time, and the sum of those times.
  final int timedAnswers;
  final int elapsedMicrosSum;

  /// The most frequent wrong answers (label → count).
  final Map<String, int> wrongAnswers;

  /// Answers without a right or wrong (Biggest Snowflake, ungraded).
  final int unscored;

  /// Thumbs of the players after the quiz (#173), without names.
  final int thumbsUp;
  final int thumbsDown;

  bool get isEmpty => games == 0 && thumbsUp + thumbsDown == 0;

  /// More thumbs up than down, or the other way round.
  bool get isLiked => thumbsUp > thumbsDown;
  bool get isDisliked => thumbsDown > thumbsUp;

  /// Average accuracy, `null` without scored answers.
  double? get hitRate => answers == 0 ? null : accuracySum / answers;

  Duration? get averageTime => timedAnswers == 0
      ? null
      : Duration(microseconds: elapsedMicrosSum ~/ timedAnswers);

  String? get mostCommonWrongAnswer => wrongAnswers.isEmpty
      ? null
      : (wrongAnswers.entries.toList()
              ..sort((a, b) => b.value.compareTo(a.value)))
            .first
            .key;

  /// From 70 % on easy, from 40 % medium, below hard; `null` with too few
  /// answers.
  SuggestedDifficulty? get suggestedDifficulty {
    final rate = hitRate;
    if (rate == null || answers < minAnswersForSuggestion) return null;
    if (rate >= 0.7) return SuggestedDifficulty.easy;
    if (rate >= 0.4) return SuggestedDifficulty.medium;
    return SuggestedDifficulty.hard;
  }

  /// The later one of two states of the same device's statistics: they only
  /// grow.
  QuestionStats newerOf(QuestionStats other) {
    int size(QuestionStats stats) =>
        stats.games +
        stats.answers +
        stats.unscored +
        stats.thumbsUp +
        stats.thumbsDown;
    return size(other) > size(this) ? other : this;
  }

  /// Both statistics together.
  QuestionStats operator +(QuestionStats other) {
    final wrong = {...wrongAnswers};
    for (final entry in other.wrongAnswers.entries) {
      wrong[entry.key] = (wrong[entry.key] ?? 0) + entry.value;
    }
    final kept =
        (wrong.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
            .take(maxWrongAnswers);
    return QuestionStats(
      games: games + other.games,
      answers: answers + other.answers,
      accuracySum: accuracySum + other.accuracySum,
      correct: correct + other.correct,
      timedAnswers: timedAnswers + other.timedAnswers,
      elapsedMicrosSum: elapsedMicrosSum + other.elapsedMicrosSum,
      wrongAnswers: {for (final entry in kept) entry.key: entry.value},
      unscored: unscored + other.unscored,
      thumbsUp: thumbsUp + other.thumbsUp,
      thumbsDown: thumbsDown + other.thumbsDown,
    );
  }

  JsonMap toJson() => {
    'games': games,
    'answers': answers,
    'accuracySum': accuracySum,
    'correct': correct,
    'timedAnswers': timedAnswers,
    'elapsedMicrosSum': elapsedMicrosSum,
    if (wrongAnswers.isNotEmpty) 'wrongAnswers': wrongAnswers,
    if (unscored > 0) 'unscored': unscored,
    if (thumbsUp > 0) 'thumbsUp': thumbsUp,
    if (thumbsDown > 0) 'thumbsDown': thumbsDown,
  };

  @override
  List<Object?> get props => [
    games,
    answers,
    accuracySum,
    correct,
    timedAnswers,
    elapsedMicrosSum,
    wrongAnswers,
    unscored,
    thumbsUp,
    thumbsDown,
  ];
}
