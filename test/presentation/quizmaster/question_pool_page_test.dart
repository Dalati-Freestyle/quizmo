import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/question_pool_repository.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/quizmaster/pool/question_pool_page.dart';

void main() {
  late MemoryQuizLibraryStore store;
  late QuestionPoolRepository repository;

  setUp(() async {
    store = MemoryQuizLibraryStore();
    repository = QuestionPoolRepository(store);
    var next = 0;
    await repository.save(
      const QuestionPool()
          .addAll(
            const [
              TrueFalseQuestion(id: 'a', prompt: 'Ist Paris groß?'),
              ShortAnswerQuestion(
                id: 'b',
                prompt: 'Hauptstadt von Italien?',
                acceptedAnswers: ['Rom'],
              ),
            ],
            createId: () => 'pool-${next++}',
            now: DateTime.utc(2026),
            tags: const ['Geografie'],
            difficulty: PoolDifficulty.easy,
          )
          .addAll(
            const [BuzzerQuestion(id: 'c', prompt: 'Wer singt das?')],
            createId: () => 'pool-${next++}',
            now: DateTime.utc(2026),
            tags: const ['Musik'],
          ),
    );
  });

  testWidgets('search, tag filter and an understandable empty result', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: QuestionPoolPage(repository: repository)),
    );
    await tester.pumpAndSettle();
    expect(find.text('3 von 3 Fragen'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('pool-search')), 'rom');
    await tester.pumpAndSettle();
    expect(find.text('1 von 3 Fragen'), findsOneWidget);
    expect(find.text('Hauptstadt von Italien?'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pool-tag-Musik')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pool-no-results')), findsOneWidget);
  });

  testWidgets('picking hands back the chosen entries', (tester) async {
    List<PoolEntry>? chosen;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => chosen = await pickFromQuestionPool(
              context,
              repository: repository,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pool-entry-pool-2')));
    await tester.pumpAndSettle();
    expect(find.text('1 übernehmen'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pool-take')));
    await tester.pumpAndSettle();
    expect(chosen!.single.question, isA<BuzzerQuestion>());
  });

  testWidgets('duplicating and deleting persist, quizzes keep their copies', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: QuestionPoolPage(repository: repository)),
    );
    await tester.pumpAndSettle();
    final copy = QuestionPool.copiesForQuiz(
      (await repository.load()).entries.take(1),
      const {},
      createId: () => 'x',
    ).single;
    Future<void> menu(String id, String action) async {
      await tester.tap(
        find.descendant(
          of: find.byKey(ValueKey('pool-entry-$id')),
          matching: find.byType(PopupMenuButton<String>),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(action).last);
      await tester.pumpAndSettle();
    }

    await menu('pool-0', 'Duplizieren');
    expect((await repository.load()).entries, hasLength(4));
    await menu('pool-0', 'Löschen');
    await tester.tap(find.widgetWithText(FilledButton, 'Löschen'));
    await tester.pumpAndSettle();
    final stored = await repository.load();
    expect(stored.entries, hasLength(3));
    expect(stored['pool-0'], isNull);
    expect(copy.prompt, 'Ist Paris groß?');
  });

  test('a broken store is reported, not replaced', () async {
    store.contents = '{not json';
    expect(repository.load(), throwsA(isA<QuestionPoolException>()));
  });
}
