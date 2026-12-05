/// Question statistics from played games (#104).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/question_stats_builder.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';

const kEpoch = 1700000000000000;

const easy = TrueFalseQuestion(
  id: 'easy',
  prompt: 'Easy?',
  correctAnswer: true,
);
const hard = MultipleChoiceQuestion(
  id: 'hard',
  prompt: 'Hard?',
  options: [
    AnswerOption(id: 'a', label: 'Paris'),
    AnswerOption(id: 'b', label: 'Bern'),
  ],
  correctOptionId: 'b',
);

Future<GameState> playGame() async {
  var now = kEpoch;
  final engine = QuizEngineBloc(
    questionBank: const [easy, hard],
    now: () => now,
  );
  Future<void> send(QuizEngineEvent event) async {
    engine.add(event);
    await pumpEventQueue();
  }

  await send(const StartGameEvent());
  for (final id in ['p1', 'p2', 'p3']) {
    await send(PlayerJoinedEvent(Player(id: id, name: id)));
  }
  await send(const StartRoundEvent('easy'));
  now += 2000000;
  for (final id in ['p1', 'p2', 'p3']) {
    await send(
      SubmitAnswerEvent(
        TrueFalseAnswer(
          playerId: id,
          questionId: 'easy',
          clientTimestampMicros: now,
          clockOffsetMicros: 0,
          value: id != 'p3',
        ),
      ),
    );
  }
  await send(const EndRoundEvent());
  await send(const NextQuestionEvent());
  now += 4000000;
  for (final id in ['p1', 'p2']) {
    await send(
      SubmitAnswerEvent(
        MultipleChoiceAnswer(
          playerId: id,
          questionId: 'hard',
          clientTimestampMicros: now,
          clockOffsetMicros: 0,
          optionId: 'a',
        ),
      ),
    );
  }
  await send(const EndRoundEvent());
  await send(const FinishQuizEvent());
  final game = engine.state.game;
  await engine.close();
  return game;
}

void main() {
  test('hit rate, answer time and common wrong answers per question', () async {
    final game = await playGame();
    expect(game.isFinished, isTrue);
    final stats = questionStatsOfGame(game);
    expect(stats['easy']!.games, 1);
    expect(stats['easy']!.answers, 3);
    expect(stats['easy']!.hitRate, closeTo(2 / 3, 1e-9));
    expect(stats['easy']!.averageTime, isNotNull);
    // p3 did not answer the hard question: a miss.
    expect(stats['hard']!.answers, 3);
    expect(stats['hard']!.hitRate, 0);
    expect(stats['hard']!.mostCommonWrongAnswer, 'Paris');
    expect(extremeQuestions(stats), (hardest: 'hard', easiest: 'easy'));
  });

  test('statistics add up and suggest a difficulty, never names', () {
    const one = QuestionStats(
      games: 1,
      answers: 4,
      accuracySum: 3,
      correct: 3,
      wrongAnswers: {'Paris': 1},
    );
    final sum = one + one;
    expect(sum.games, 2);
    expect(sum.answers, 8);
    expect(sum.wrongAnswers, {'Paris': 2});
    expect(sum.suggestedDifficulty, SuggestedDifficulty.easy);
    expect(one.suggestedDifficulty, isNull);
    expect(QuestionStats.fromJson(sum.toJson()), sum);
    expect(sum.toJson().toString(), isNot(contains('p1')));
  });

  test('the pool learns from a finished game, also for pool copies', () async {
    final game = await playGame();
    final quiz = Quiz(
      id: 'quiz',
      name: 'Abend',
      description: 'd',
      category: 'c',
      questions: const [easy, hard],
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );
    var counter = 0;
    final pool = const QuestionPool().withGameStats(
      quiz,
      questionStatsOfGame(game),
      createId: () => 'pool-${counter++}',
      now: DateTime.utc(2026),
    );
    expect(pool.entries, hasLength(2));
    final hardEntry = pool.entries.firstWhere(
      (entry) => entry.origin == 'quiz/hard',
    );
    expect(hardEntry.stats.games, 1);
    // A second game adds up.
    final again = pool.withGameStats(
      quiz,
      questionStatsOfGame(game),
      createId: () => 'pool-${counter++}',
      now: DateTime.utc(2026),
    );
    expect(again.entries, hasLength(2));
    expect(
      again.entries.firstWhere((e) => e.origin == 'quiz/hard').stats.games,
      2,
    );
    // Stored with the pool, optional in the export.
    final decoded = QuestionPool.decode(again.encode());
    expect(decoded.entries.first.stats.games, 2);
    expect(
      QuestionPool.decode(again.withoutStats().encode()).entries.first.stats,
      const QuestionStats(),
    );
  });

  test('Biggest Snowflake games count plays but no hit rate', () {
    const stats = QuestionStats(games: 1, unscored: 3);
    expect(stats.hitRate, isNull);
    expect(stats.suggestedDifficulty, isNull);
  });
}
