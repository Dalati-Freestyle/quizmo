/// Feeds the statistics of a finished game into the question pool (#104),
/// without anything to do for the host. Only real games count, never the
/// preview.
library;

import 'package:flutter/foundation.dart';

import '../../../core/data/question_pool_repository.dart';
import '../../../core/data/question_stats_builder.dart';
import '../../../core/models/models.dart';
import '../../../core/sync/clock.dart';
import 'question_pool_store.dart';

/// Writes to the pool one after the other: the thumbs may follow while the
/// answers of the same game are still being saved.
Future<void> _queue = Future.value();

/// Adds what happened to the questions of [quiz] in [game] to the pool.
Future<void> recordQuestionStats(
  Quiz quiz,
  GameState game, {
  QuestionPoolRepository? repository,
}) => _queue = _queue.then(
  (_) => _record(quiz, () => questionStatsOfGame(game), repository),
);

/// Adds the thumbs the players of [game] gave (#173); call it once, when the
/// lobby moves on.
Future<void> recordQuestionRatings(
  Quiz quiz,
  GameState game, {
  QuestionPoolRepository? repository,
}) => _queue = _queue.then(
  (_) => _record(quiz, () => questionRatingStatsOfGame(game), repository),
);

Future<void> _record(
  Quiz quiz,
  Map<String, QuestionStats> Function() read,
  QuestionPoolRepository? repository,
) async {
  try {
    final stats = read();
    if (stats.isEmpty) return;
    final store = repository ?? createQuestionPoolRepository();
    final pool = await store.load();
    await store.save(
      pool.withGameStats(
        quiz,
        stats,
        createId: () => newId('pool'),
        now: DateTime.now().toUtc(),
      ),
    );
  } on Object catch (error) {
    // The game itself is unaffected; the statistics just miss this game.
    debugPrint('Question statistics not saved: $error');
  }
}
