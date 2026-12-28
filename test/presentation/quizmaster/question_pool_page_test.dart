import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/question_pool_repository.dart';
import 'package:quizmo/core/data/quiz_repository.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/quizmaster/pool/question_pool_page.dart';

void main() {
  late MemoryQuizLibraryStore store;
  late QuestionPoolRepository repository;
  late _Library quizzes;

  setUp(() async {
    // An empty library unless a test fills it.
    quizzes = _Library();
    QuestionPoolPage.quizRepository = () => quizzes;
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
    _tallScreen(tester);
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
    _tallScreen(tester);
    _tallScreen(tester);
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
    _tallScreen(tester);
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

  testWidgets('a random quiz goes to the library and counts as used', (
    tester,
  ) async {
    _tallScreen(tester);
    final library = quizzes;
    await tester.pumpWidget(
      MaterialApp(home: QuestionPoolPage(repository: repository)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pool-random-quiz')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('random-count')), '5');
    await tester.enterText(find.byKey(const ValueKey('random-tag-Musik')), '1');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('random-create')));
    await tester.pumpAndSettle();
    // Only three questions: the shortfall is explained first.
    expect(
      find.text('Insgesamt: 5 gewünscht, 2 passende Fragen.'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('random-anyway')));
    await tester.pumpAndSettle();
    final quiz = (await tester.runAsync(library.loadAll))!.single;
    expect(quiz.name, 'Zufallsquiz');
    expect(quiz.questions, hasLength(2));
    expect(quiz.questions.any((q) => q is BuzzerQuestion), isTrue);
    final pool = (await tester.runAsync(repository.load))!;
    expect(pool.entries.where((e) => e.timesUsed == 1), hasLength(2));
    expect(find.textContaining('1× verwendet'), findsWidgets);
    // Unused only: the true/false question is left.
    await tester.tap(find.byKey(const ValueKey('pool-only-unused')));
    await tester.pumpAndSettle();
    expect(find.text('1 von 3 Fragen'), findsOneWidget);
  });

  testWidgets('opening the pool takes every quiz question (#4)', (
    tester,
  ) async {
    _tallScreen(tester);
    await tester.runAsync(
      () => quizzes.save(
        Quiz(
          id: 'quiz',
          name: 'Bundesländer',
          description: 'd',
          category: 'c',
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
          questions: const [
            TrueFalseQuestion(
              id: 'q',
              prompt: 'Ist Bremen ein Bundesland?',
              correctAnswer: true,
            ),
          ],
        ),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(home: QuestionPoolPage(repository: repository)),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();
    expect(find.text('4 von 4 Fragen'), findsOneWidget);
    expect(find.textContaining('Bundesländer'), findsOneWidget);
    final stored = (await tester.runAsync(repository.load))!;
    expect(stored.entries.last.origin, 'quiz/q');
  });

  testWidgets('entries without tags are found and completed together', (
    tester,
  ) async {
    _tallScreen(tester);
    await tester.runAsync(
      () async => repository.save(
        (await repository.load()).addAll(
          const [
            TrueFalseQuestion(id: 'x', prompt: 'Ohne alles 1'),
            TrueFalseQuestion(id: 'y', prompt: 'Ohne alles 2'),
          ],
          createId: () => 'n${DateTime.now().microsecondsSinceEpoch}',
          now: DateTime.utc(2026),
        ),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(home: QuestionPoolPage(repository: repository)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pool-gap-tags')));
    await tester.pumpAndSettle();
    expect(find.text('2 von 5 Fragen'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pool-select-all')));
    await tester.pumpAndSettle();
    expect(find.text('2 ausgewählt'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pool-complete')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('pool-tags')),
      'Allgemein',
    );
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('pool-category')),
        matching: find.byType(EditableText),
      ),
      'Wissen',
    );
    await tester.tap(find.byKey(const ValueKey('pool-meta-save')));
    await tester.pumpAndSettle();
    // Nothing without tags is left.
    expect(find.text('0 von 5 Fragen'), findsOneWidget);
    final stored = (await tester.runAsync(repository.load))!;
    final completed = stored.entries.where((e) => e.tags.contains('Allgemein'));
    expect(completed, hasLength(2));
    expect(completed.every((e) => e.question.category == 'Wissen'), isTrue);
  });
}

/// The quiz library without example quizzes.
class _Library implements QuizRepository {
  @override
  Future<void> saveAll(List<Quiz> quizzes) async {
    for (final quiz in quizzes) {
      await save(quiz);
    }
  }

  final List<Quiz> quizzes = [];

  @override
  Future<List<Quiz>> loadAll() async => [...quizzes];

  @override
  Future<void> save(Quiz quiz) async {
    quizzes.removeWhere((q) => q.id == quiz.id);
    quizzes.add(quiz);
  }

  @override
  Future<void> delete(String quizId) async =>
      quizzes.removeWhere((q) => q.id == quizId);

  @override
  Future<int?> newerSchemaVersion() async => null;

  @override
  Future<void> recreateExamples(DateTime timestamp) async {}
}

/// Room for the whole pool list (it is built lazily).
void _tallScreen(WidgetTester tester) {
  tester.view.physicalSize = const Size(1400, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}
