/// The quality check (#5) in the editor and at the start gate.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/quiz_repository.dart';
import 'package:quizmo/core/engine/quiz_quality.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:quizmo/presentation/quizmaster/editor/question_editor.dart';
import 'package:quizmo/presentation/quizmaster/editor/quiz_editor_page.dart';
import 'package:quizmo/presentation/quizmaster/editor/quiz_library_page.dart';
import 'package:quizmo/presentation/quizmaster/quality_check_view.dart';

Quiz quizOf(String name, List<Question> questions, {List<Team>? teams}) => Quiz(
  id: 'quiz-$name',
  name: name,
  description: 'Description',
  category: 'Category',
  questions: questions,
  teams: teams ?? const [],
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

const clean = TrueFalseQuestion(
  id: 'clean',
  prompt: 'The earth is round.',
  correctAnswer: true,
);

/// Valid, but two options read the same: a warning.
const duplicateOptions = MultipleChoiceQuestion(
  id: 'duplicates',
  prompt: 'Capital of France?',
  options: [
    AnswerOption(id: 'a', label: 'Paris'),
    AnswerOption(id: 'b', label: 'paris'),
    AnswerOption(id: 'c', label: 'Lyon'),
  ],
  correctOptionId: 'a',
);

/// No prompt: a blocking error of the model validation.
const withoutPrompt = TrueFalseQuestion(
  id: 'no-prompt',
  prompt: '',
  correctAnswer: true,
);

void useLargeScreen(WidgetTester tester) {
  tester.view.physicalSize = const Size(1600, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Opens the library for hosting; returns what it hands back.
Future<List<Quiz?>> pumpLibrary(WidgetTester tester, List<Quiz> quizzes) async {
  final results = <Quiz?>[];
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: const [AppLocalizations.delegate],
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async => results.add(
              await Navigator.of(context).push<Quiz>(
                MaterialPageRoute<Quiz>(
                  builder: (_) => QuizLibraryPage(
                    repository: InMemoryQuizRepository(quizzes),
                    createId: () => 'new-id',
                    now: () => DateTime.utc(2026, 2),
                    selectForHosting: true,
                  ),
                ),
              ),
            ),
            child: const Text('open library'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open library'));
  await tester.pumpAndSettle();
  return results;
}

Future<void> tapHost(WidgetTester tester) async {
  final host = find.text('Host this quiz');
  expect(host, findsOneWidget);
  await tester.ensureVisible(host);
  await tester.tap(host);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a Meme-Party is hosted without a quiz in the library', (
    tester,
  ) async {
    useLargeScreen(tester);
    final results = await pumpLibrary(tester, const []);
    await tester.tap(find.byKey(const ValueKey('host-quick-meme-party')));
    await tester.pumpAndSettle();
    final quiz = results.single!;
    expect(quiz.format, const MemeFormat());
    expect(quiz.questions, isEmpty);
  });

  testWidgets('the result list names severity, place and explanation', (
    tester,
  ) async {
    useLargeScreen(tester);
    final quiz = quizOf('List', const [clean, duplicateOptions, withoutPrompt]);
    final report = checkQuizQuality(quiz);
    final opened = <QualityFinding>[];
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        home: Scaffold(
          body: QualityFindingList(
            quiz: quiz,
            report: report,
            onOpen: opened.add,
          ),
        ),
      ),
    );
    // Errors first; severity in words, never by colour alone.
    expect(find.text('Error · Question 3: Untitled question'), findsOneWidget);
    expect(find.text('Question "no-prompt" needs a prompt.'), findsOneWidget);
    expect(find.text('Note · Question 2: Capital of France?'), findsOneWidget);
    expect(
      find.text('The answer option "Paris" appears more than once.'),
      findsOneWidget,
    );
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('quality-finding-0'))).dy,
      lessThan(
        tester.getTopLeft(find.byKey(const ValueKey('quality-finding-1'))).dy,
      ),
    );
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
    expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);

    // Every entry is a button, also for keyboard and screen reader.
    final handle = tester.ensureSemantics();
    expect(
      tester.getSemantics(find.byKey(const ValueKey('quality-finding-1'))),
      isSemantics(isButton: true, hasTapAction: true),
    );
    handle.dispose();
    await tester.tap(find.byKey(const ValueKey('quality-finding-1')));
    expect(opened.single.part, const QuizQuestionPart('duplicates'));
  });

  testWidgets(
    'the editor leads to the question and checks again without losing changes',
    (tester) async {
      useLargeScreen(tester);
      final repository = InMemoryQuizRepository();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [AppLocalizations.delegate],
          home: QuizEditorPage(
            repository: repository,
            quiz: quizOf(
              'Editor',
              const [clean, withoutPrompt],
              teams: const [
                Team(id: 't1', name: 'Red'),
                Team(id: 't2', name: 'Red'),
              ],
            ),
            createId: () => 'new-id',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('quality-panel')), findsNothing);

      // An unsaved change that must survive the check.
      await tester.enterText(
        find.widgetWithText(TextField, 'Name'),
        'Renamed quiz',
      );
      await tester.pump(const Duration(seconds: 2));

      await tester.tap(find.byKey(const ValueKey('editor-quality-check')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('quality-panel')), findsOneWidget);
      expect(find.textContaining('Errors: 1 · Notes: 1'), findsOneWidget);
      expect(find.byKey(const ValueKey('quality-outdated')), findsNothing);

      // The warning about the teams leads to a setting, not to a page.
      await tester.tap(find.text('Note · Teams'));
      await tester.pumpAndSettle();
      expect(find.byType(QuestionEditorPage), findsNothing);
      expect(tester.takeException(), isNull);

      // The error leads straight into the affected question.
      await tester.tap(find.text('Error · Question 2: Untitled question'));
      await tester.pumpAndSettle();
      expect(find.byType(QuestionEditorPage), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).first, 'Now complete');
      await tester.tap(find.text('Save question'));
      await tester.pumpAndSettle();

      // The list still shows the old run and says so.
      expect(find.byKey(const ValueKey('quality-outdated')), findsOneWidget);
      expect(find.textContaining('Errors: 1 · Notes: 1'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('quality-rerun')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('quality-outdated')), findsNothing);
      expect(find.textContaining('Errors: 1'), findsNothing);
      expect(find.textContaining('Notes: 1.'), findsOneWidget);
      expect(find.text('Note · Teams'), findsOneWidget);

      // Nothing was lost or saved by checking.
      expect(find.text('Renamed quiz'), findsOneWidget);
      expect(find.text('Now complete'), findsOneWidget);
      expect(await repository.loadAll(), isEmpty);

      await tester.tap(find.byKey(const ValueKey('quality-close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('quality-panel')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a clean quiz reports that nothing was found', (tester) async {
    useLargeScreen(tester);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        home: QuizEditorPage(
          repository: InMemoryQuizRepository(),
          quiz: quizOf('Clean', const [clean]),
          createId: () => 'new-id',
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('editor-quality-check')));
    await tester.pumpAndSettle();
    expect(
      find.text('No problems found. The quiz can be started.'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('quality-finding-0')), findsNothing);
  });

  group('start gate', () {
    testWidgets('a quiz without findings starts at once', (tester) async {
      useLargeScreen(tester);
      final quiz = quizOf('Ready', const [clean]);
      final results = await pumpLibrary(tester, [quiz]);
      await tapHost(tester);
      expect(find.byKey(const ValueKey('quality-gate')), findsNothing);
      expect(results.single?.id, quiz.id);
    });

    testWidgets('warnings must be confirmed deliberately', (tester) async {
      useLargeScreen(tester);
      final quiz = quizOf('Warned', const [clean, duplicateOptions]);
      final results = await pumpLibrary(tester, [quiz]);

      await tapHost(tester);
      expect(find.byKey(const ValueKey('quality-gate')), findsOneWidget);
      expect(find.text('Check before starting'), findsOneWidget);
      expect(
        find.text('Note · Question 2: Capital of France?'),
        findsOneWidget,
      );
      expect(results, isEmpty);

      // Cancelling keeps the host in the library.
      await tester.tap(find.byKey(const ValueKey('quality-gate-cancel')));
      await tester.pumpAndSettle();
      expect(results, isEmpty);
      expect(find.text('Host this quiz'), findsOneWidget);

      await tapHost(tester);
      await tester.tap(find.byKey(const ValueKey('quality-gate-start')));
      await tester.pumpAndSettle();
      expect(results.single?.id, quiz.id);
    });

    testWidgets('blocking errors prevent the start and lead to the editor', (
      tester,
    ) async {
      useLargeScreen(tester);
      // Nothing to play: the one blocking rule beyond the validation.
      final quiz = quizOf('Blocked', const []);
      final results = await pumpLibrary(tester, [quiz]);

      await tapHost(tester);
      expect(find.text('Cannot start'), findsOneWidget);
      expect(find.text('The quiz has no questions yet.'), findsOneWidget);
      expect(find.byKey(const ValueKey('quality-gate-start')), findsNothing);
      expect(find.text('Start anyway'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('quality-gate-fix')));
      await tester.pumpAndSettle();
      // The editor opens with the check on screen; nothing was started.
      expect(find.byType(QuizEditorPage), findsOneWidget);
      expect(find.byKey(const ValueKey('quality-panel')), findsOneWidget);
      expect(results, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a finding of the gate opens its question in the editor', (
      tester,
    ) async {
      useLargeScreen(tester);
      final quiz = quizOf('Jump', const [clean, duplicateOptions]);
      final results = await pumpLibrary(tester, [quiz]);
      await tapHost(tester);
      await tester.tap(find.text('Note · Question 2: Capital of France?'));
      await tester.pumpAndSettle();
      expect(find.byType(QuestionEditorPage), findsOneWidget);
      expect(results, isEmpty);
    });
  });
}
