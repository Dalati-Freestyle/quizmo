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

/// Adds what happened to the questions of [quiz] in [game] to the pool.
Future<void> recordQuestionStats(
  Quiz quiz,
  GameState game, {
  QuestionPoolRepository? repository,
}) async {
  try {
    final store = repository ?? createQuestionPoolRepository();
    final stats = questionStatsOfGame(game);
    if (stats.isEmpty) return;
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
