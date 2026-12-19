/// Statistics of the questions of one finished game (#104), from its
/// session report. Practice answers (poker teams without chips, knock-out
/// teams that are out still answer for fun) count like others; answers of
/// players who were not eligible do not.
library;

import 'dart:convert';

import '../models/models.dart';
import 'session_report.dart';

/// Question id → what happened to the question in [game].
Map<String, QuestionStats> questionStatsOfGame(GameState game) {
  final report = SessionReport.fromGame(game, title: '');
  final unscoredGame = game.snowflake != null;
  final byQuestion = <String, List<ReportAnswer>>{};
  for (final answer in report.answers) {
    byQuestion.putIfAbsent(answer.questionId, () => []).add(answer);
  }
  return {
    for (final MapEntry(key: id, value: answers) in byQuestion.entries)
      id: _statsOf(answers, unscored: unscoredGame),
  };
}

/// The thumbs of [game] (#173) as statistics to add, without names. They come
/// in after the game ended, so they are counted apart from the answers.
Map<String, QuestionStats> questionRatingStatsOfGame(GameState game) => {
  for (final id in game.questionRatings.keys)
    if (game.ratingsOf(id) case (:final up, :final down) when up + down > 0)
      id: QuestionStats(thumbsUp: up, thumbsDown: down),
};

QuestionStats _statsOf(List<ReportAnswer> rows, {required bool unscored}) {
  var answers = 0;
  var accuracySum = 0.0;
  var correct = 0;
  var timed = 0;
  var elapsed = 0;
  var notScored = 0;
  final wrong = <String, int>{};
  // A team that did not answer is one miss, not one per member.
  final answeredBy = {
    for (final row in rows)
      if (row.status != ReportAnswerStatus.noAnswer &&
          row.status != ReportAnswerStatus.notEligible)
        row.teamId ?? row.playerId,
  };
  final missed = <String>{};
  // Only who buzzed answers a buzzer question.
  final buzzer = rows.any((row) => row.buzzer);
  for (final row in rows) {
    final given = switch (row.status) {
      ReportAnswerStatus.correct ||
      ReportAnswerStatus.partial ||
      ReportAnswerStatus.incorrect ||
      ReportAnswerStatus.ungraded => true,
      ReportAnswerStatus.noAnswer ||
      ReportAnswerStatus.notEligible ||
      ReportAnswerStatus.teamAnswered => false,
    };
    if (!given) {
      // Not answering an open question counts as a miss.
      final who = row.teamId ?? row.playerId;
      if (row.status == ReportAnswerStatus.noAnswer &&
          !unscored &&
          !buzzer &&
          !answeredBy.contains(who) &&
          missed.add(who)) {
        answers++;
      }
      continue;
    }
    if (row.elapsedMicros case final micros? when !row.buzzer) {
      timed++;
      elapsed += micros;
    }
    final accuracy = row.accuracy;
    if (unscored || accuracy == null) {
      notScored++;
      continue;
    }
    answers++;
    accuracySum += accuracy;
    if (accuracy >= 1) {
      correct++;
    } else if (_readable(row.answer) case final label?) {
      wrong[label] = (wrong[label] ?? 0) + 1;
    }
  }
  return const QuestionStats(games: 0) +
      QuestionStats(
        games: 1,
        answers: answers,
        accuracySum: accuracySum,
        correct: correct,
        timedAnswers: timed,
        elapsedMicrosSum: elapsed,
        wrongAnswers: wrong,
        unscored: notScored,
      );
}

/// The report label of an answer as people read it: lists of options or
/// items (JSON in the report) become "A, B", pairs "A → B".
String? _readable(String? label) {
  final text = label?.trim();
  if (text == null || text.isEmpty) return null;
  if (!text.startsWith('[')) return text;
  try {
    final items = jsonDecode(text) as List<Object?>;
    return [
      for (final item in items.whereType<Map<String, Object?>>())
        if (item['label'] case final String label)
          label
        else
          '${item['left'] ?? item['left_id']} → ${item['right'] ?? item['right_id']}',
    ].join(', ');
  } on Object {
    return text;
  }
}

/// The hardest and the easiest question of [stats] (by hit rate, ties by
/// id), or `null` without scored answers.
({String hardest, String easiest})? extremeQuestions(
  Map<String, QuestionStats> stats,
) {
  final rated =
      [
        for (final entry in stats.entries)
          if (entry.value.hitRate case final rate?) (entry.key, rate),
      ]..sort((a, b) {
        final byRate = a.$2.compareTo(b.$2);
        return byRate != 0 ? byRate : a.$1.compareTo(b.$1);
      });
  if (rated.length < 2) return null;
  return (hardest: rated.first.$1, easiest: rated.last.$1);
}
