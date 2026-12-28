/// The host moves the lobby on to the next quiz (#141, #143): a new engine
/// with the same players, the overall standing, and a recovery that saves
/// the new quiz.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/quizmaster/host_dashboard_page.dart';

import '../helpers/memory_recovery_store.dart';

Quiz _quiz(String id, String name, String questionId) => Quiz(
  id: id,
  name: name,
  description: 'Test',
  category: 'Test',
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
  questions: [
    TrueFalseQuestion(id: questionId, prompt: '$name?', correctAnswer: true),
  ],
);

void main() {
  testWidgets('the next quiz keeps the players and counts the standing', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = MemoryRecoveryStore();
    await tester.pumpWidget(
      MaterialApp(
        home: HostDashboardPage(
          quiz: _quiz('a', 'Erstes', 'q1'),
          recoveryStore: store,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final page = tester.state<HostDashboardPageState>(
      find.byType(HostDashboardPage),
    );
    final first = page.engine;
    // Players that joined over the network carry resume tokens.
    first.resumeTokenHashes.addAll({'p1': 'a' * 64, 'p2': 'b' * 64});
    first
      ..add(const PlayerJoinedEvent(Player(id: 'p1', name: 'Ada')))
      ..add(const PlayerJoinedEvent(Player(id: 'p2', name: 'Bob')))
      ..add(const StartGameEvent())
      ..add(
        const CorrectScoreEvent(
          requestId: 'r',
          playerId: 'p2',
          delta: 100,
          reason: 'Sieg',
        ),
      )
      ..add(const FinishQuizEvent(early: true));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('next-quiz-banner')), findsOneWidget);
    expect(find.byKey(const ValueKey('lobby-totals')), findsOneWidget);

    await tester.runAsync(
      () => page.startNextQuiz(_quiz('b', 'Zweites', 'q2')),
    );
    // The old recovery lets go of the store on real futures, then the next
    // one starts.
    for (var i = 0; i < 5; i++) {
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
    }
    await tester.pumpAndSettle();
    final next = page.engine;
    expect(identical(next, first), isFalse);
    expect(first.isClosed, isTrue);
    final game = next.state.game;
    expect(game.players.keys, unorderedEquals(['p1', 'p2']));
    expect(game.questionBank.single.id, 'q2');
    expect(game.isFinished, isFalse);
    expect(game.lobbyTotals.games, ['Erstes']);
    expect(game.lobbyTotals.playerPoints, {'p2': 2, 'p1': 1});
    expect(next.recoverySessionId, first.recoverySessionId);
    expect(find.text('Quizmaster · Zweites'), findsOneWidget);
    expect(find.byKey(const ValueKey('next-quiz-banner')), findsNothing);
    // The recovery now saves the second quiz.
    final saved = (await tester.runAsync(store.read))!.decode();
    expect(saved.quiz.name, 'Zweites');
  });
}
