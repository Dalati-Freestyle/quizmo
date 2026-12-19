/// Thumbs for the questions after the quiz (#173).
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/question_stats_builder.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';

void main() {
  late QuizEngineBloc engine;
  GameState game() => engine.state.game;
  Future<void> send(QuizEngineEvent event) async {
    engine.add(event);
    await pumpEventQueue();
  }

  Future<void> rate(String player, String question, bool? up) =>
      send(RateQuestionEvent(playerId: player, questionId: question, up: up));

  setUp(() async {
    engine = QuizEngineBloc(
      questionBank: const [
        TrueFalseQuestion(id: 'q1', prompt: 'One', correctAnswer: true),
        TrueFalseQuestion(id: 'q2', prompt: 'Two', correctAnswer: true),
      ],
    );
    await send(const StartGameEvent());
    await send(const PlayerJoinedEvent(Player(id: 'a', name: 'Ada')));
    await send(const PlayerJoinedEvent(Player(id: 'b', name: 'Ben')));
    await send(const StartRoundEvent('q1'));
    await send(const EndRoundEvent());
  });
  tearDown(() => engine.close());

  test('only after the end, only played questions, one per player', () async {
    await rate('a', 'q1', true);
    expect(game().questionRatings, isEmpty);
    await send(const FinishQuizEvent(early: true));
    expect(game().isFinished, isTrue);
    await rate('a', 'q1', true);
    await rate('b', 'q1', true);
    await rate('b', 'q1', false);
    await rate('x', 'q1', true);
    await rate('a', 'q2', true);
    expect(game().questionRatings, {
      'q1': {'a': true, 'b': false},
    });
    expect(game().ratingsOf('q1'), (up: 1, down: 1));
    await rate('b', 'q1', null);
    expect(game().ratingsOf('q1'), (up: 1, down: 0));
  });

  test('guests see only their own, statistics only counts', () async {
    await send(const FinishQuizEvent(early: true));
    await rate('a', 'q1', true);
    await rate('b', 'q1', false);
    expect(game().redactedForPlayers().questionRatings, isEmpty);
    final own = playerAnswersOf(game(), 'a');
    expect(own.ratings, {'q1': true});
    expect(
      PlayerAnswers.fromJson(
        jsonDecode(jsonEncode(own.withDrafts(const []).toJson()))
            as Map<String, dynamic>,
      ).ratings,
      own.ratings,
    );
    final stats = questionRatingStatsOfGame(game());
    expect(stats.keys, ['q1']);
    expect((stats['q1']!.thumbsUp, stats['q1']!.thumbsDown), (1, 1));
    expect(stats['q1']!.games, 0, reason: 'the game itself counted already');
    expect(jsonEncode(stats['q1']!.toJson()), isNot(contains('Ada')));
    // A recovered game still has them.
    final restored = GameState.fromJson(
      jsonDecode(jsonEncode(game().toJson())) as Map<String, dynamic>,
    );
    expect(restored.questionRatings, game().questionRatings);
  });

  test('statistics add up and old pools read without them', () {
    final sum =
        const QuestionStats(games: 2, thumbsUp: 1) +
        const QuestionStats(thumbsUp: 2, thumbsDown: 1);
    expect((sum.games, sum.thumbsUp, sum.thumbsDown), (2, 3, 1));
    expect(sum.isLiked, isTrue);
    expect(QuestionStats.fromJson(sum.toJson()), sum);
    expect(QuestionStats.fromJson(const {'games': 1}).thumbsUp, 0);
    final pool = PoolEntry(
      question: const TrueFalseQuestion(id: 'q', prompt: '?'),
      addedAt: DateTime.utc(2026),
      stats: sum,
    );
    expect(const PoolFilter(liked: true).matches(pool), isTrue);
    expect(const PoolFilter(liked: false).matches(pool), isFalse);
    expect(const PoolFilter(liked: true).copyWith(liked: null).isEmpty, isTrue);
  });
}
