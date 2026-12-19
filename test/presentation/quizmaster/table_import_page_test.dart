import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/question_pool_repository.dart';
import 'package:quizmo/core/data/quiz_repository.dart';
import 'package:quizmo/core/data/table/question_table.dart';
import 'package:quizmo/core/data/table/table_file.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:quizmo/presentation/quizmaster/editor/quiz_editor_page.dart';
import 'package:quizmo/presentation/quizmaster/pool/question_pool_page.dart';
import 'package:quizmo/presentation/quizmaster/table_import/table_import_page.dart';

Uint8List _fixture(String name) =>
    File('test/fixtures/table/$name').readAsBytesSync();

void main() {
  late QuestionPoolRepository repository;
  late List<({String name, Uint8List bytes, String mimeType})> saved;

  void pick(String name, Uint8List bytes) {
    tableFilePicker = (_) async => (name: name, read: () async => bytes);
  }

  setUp(() async {
    final originalPicker = tableFilePicker;
    final originalSaver = tableFileSaver;
    addTearDown(() {
      tableFilePicker = originalPicker;
      tableFileSaver = originalSaver;
    });
    saved = [];
    tableFileSaver =
        (fileName, bytes, {required dialogTitle, required mimeType}) async {
          saved.add((name: fileName, bytes: bytes, mimeType: mimeType));
          return true;
        };
    QuestionPoolPage.quizRepository = _Library.new;
    repository = QuestionPoolRepository(MemoryQuizLibraryStore());
    var next = 0;
    await repository.save(
      const QuestionPool().addAll(
        const [
          TrueFalseQuestion(
            id: 'a',
            prompt: 'Ist Paris groß?',
            correctAnswer: true,
          ),
          BuzzerQuestion(id: 'c', prompt: 'Wer singt das?'),
        ],
        createId: () => 'pool-${next++}',
        now: DateTime.utc(2026),
        tags: const ['Geografie'],
      ),
    );
  });

  Future<void> openPool(WidgetTester tester, {Locale? locale}) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        supportedLocales: locale == null
            ? const [Locale('en', 'US')]
            : AppLocalizations.supportedLocales,
        localizationsDelegates: locale == null
            ? null
            : const [
                AppLocalizations.delegate,
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
        home: QuestionPoolPage(repository: repository),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tableMenu(WidgetTester tester, String item) async {
    await tester.tap(find.byKey(const ValueKey('pool-table-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(item).last);
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, String key, String item) async {
    final field = find.byKey(ValueKey(key));
    await tester.ensureVisible(field);
    await tester.pumpAndSettle();
    await tester.tap(field);
    await tester.pumpAndSettle();
    await tester.tap(find.text(item).last);
    await tester.pumpAndSettle();
  }

  testWidgets('faulty rows are named and block nothing; cancel keeps the '
      'pool', (tester) async {
    pick('fragen_fehler.csv', _fixture('fragen_fehler.csv'));
    await openPool(tester);
    await tableMenu(tester, 'Fragen aus Tabelle importieren');
    await tester.tap(find.byKey(const ValueKey('table-pick')));
    await tester.pumpAndSettle();

    expect(
      tester.widget<Text>(find.byKey(const ValueKey('table-summary'))).data,
      '3 von 21 Zeilen werden importiert. '
      '17 Zeilen haben Fehler und werden nicht importiert. '
      '1 Duplikate werden übersprungen.',
    );
    expect(find.text('3 Fragen importieren'), findsOneWidget);
    // The state of a row is a word, and the reason stands next to it.
    expect(find.textContaining('Zeile 2 · Gültig'), findsOneWidget);
    expect(find.textContaining('Zeile 3 · Fehler'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('table-filter-errors')));
    await tester.pumpAndSettle();
    expect(find.textContaining('· Gültig'), findsNothing);
    expect(find.textContaining('· Fehler'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('table-cancel')));
    await tester.pumpAndSettle();
    expect(find.text('2 von 2 Fragen'), findsOneWidget);
    expect((await tester.runAsync(repository.load))!.entries, hasLength(2));
  });

  testWidgets('importing adds the valid rows with tags and difficulty', (
    tester,
  ) async {
    pick('fragen_excel.xlsx', _fixture('fragen_excel.xlsx'));
    await openPool(tester);
    await tableMenu(tester, 'Fragen aus Tabelle importieren');
    await tester.tap(find.byKey(const ValueKey('table-pick')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Excel-Arbeitsmappe, Blatt'), findsOneWidget);
    expect(
      find.text('Die Arbeitsmappe hat 2 Blätter. Gelesen wird nur das erste.'),
      findsOneWidget,
    );
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('table-summary'))).data,
      startsWith('9 von 12 Zeilen werden importiert.'),
    );
    await tester.tap(find.byKey(const ValueKey('table-import')));
    await tester.pumpAndSettle();
    expect(find.text('11 von 11 Fragen'), findsOneWidget);
    final pool = (await tester.runAsync(repository.load))!;
    expect(pool.entries, hasLength(11));
    final imported = pool.entries.skip(2).toList();
    expect(imported.map((entry) => entry.id).toSet(), hasLength(9));
    expect(imported.any((entry) => entry.tags.isNotEmpty), isTrue);
    expect(imported.any((entry) => entry.difficulty != null), isTrue);
    for (final entry in imported) {
      expect(entry.question.hasSolution, isTrue, reason: entry.question.prompt);
      expect(
        Quiz(
          id: 'q',
          name: 'n',
          description: 'd',
          category: 'c',
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
          questions: [entry.question],
        ).validationErrors(),
        isEmpty,
        reason: entry.question.prompt,
      );
    }

    // The same file again: everything is a duplicate, nothing to import.
    await tableMenu(tester, 'Fragen aus Tabelle importieren');
    await tester.tap(find.byKey(const ValueKey('table-pick')));
    await tester.pumpAndSettle();
    expect(find.text('0 Fragen importieren'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('table-import')))
          .onPressed,
      isNull,
    );
    expect(find.textContaining('· Duplikat'), findsWidgets);
  });

  testWidgets('columns of a foreign table are assigned by hand', (
    tester,
  ) async {
    pick(
      'eigene.csv',
      utf8.encode(
        'Text;Richtig\r\n'
        'Ist Bremen ein Bundesland?;ja\r\n'
        'Ist Köln ein Bundesland?;nein\r\n'
        'Ist Ulm ein Bundesland?;vielleicht\r\n',
      ),
    );
    await openPool(tester);
    await tableMenu(tester, 'Fragen aus Tabelle importieren');
    await tester.tap(find.byKey(const ValueKey('table-pick')));
    await tester.pumpAndSettle();
    // Nothing recognised: the assistant says what is missing.
    expect(
      find.byKey(const ValueKey('table-mapping-problem-0')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('table-summary')), findsNothing);
    expect(find.text('0 Fragen importieren'), findsOneWidget);

    await choose(tester, 'table-map-question', 'Spalte A · Text');
    await choose(tester, 'table-map-solution', 'Spalte B · Richtig');
    await choose(tester, 'table-fixed-kind', 'Wahr/Falsch');
    expect(find.byKey(const ValueKey('table-mapping-problem-0')), findsNothing);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('table-summary'))).data,
      '2 von 3 Zeilen werden importiert. '
      '1 Zeilen haben Fehler und werden nicht importiert.',
    );
    // A solution is never guessed.
    expect(find.textContaining('ist weder Wahr noch Falsch'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('table-import')));
    await tester.pumpAndSettle();
    final pool = (await tester.runAsync(repository.load))!;
    expect(
      pool.entries.skip(2).map((entry) => entry.question),
      everyElement(isA<TrueFalseQuestion>()),
    );
    expect(pool.entries.skip(2).map((entry) => entry.question.prompt), [
      'Ist Bremen ein Bundesland?',
      'Ist Köln ein Bundesland?',
    ]);
  });

  testWidgets('a file that is no table is reported in the assistant', (
    tester,
  ) async {
    pick('bild.csv', Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 0, 1, 2, 3]));
    await openPool(tester);
    await tableMenu(tester, 'Fragen aus Tabelle importieren');
    await tester.tap(find.byKey(const ValueKey('table-pick')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('table-file-error')), findsOneWidget);
    expect(find.byKey(const ValueKey('table-import')), findsNothing);
  });

  testWidgets('the templates come back without an error, in both languages', (
    tester,
  ) async {
    await openPool(tester);
    await tableMenu(tester, 'Vorlage als CSV');
    await tableMenu(tester, 'Vorlage als Excel-Datei');
    await openPool(tester, locale: const Locale('en'));
    await tableMenu(tester, 'Template as CSV');
    expect(saved.map((file) => file.name), [
      'quizmo-fragen-vorlage-v1.csv',
      'quizmo-fragen-vorlage-v1.xlsx',
      'quizmo-questions-template-v1.csv',
    ]);
    for (final (index, file) in saved.indexed) {
      final sheet = readTableFile(file.bytes);
      expect(sheet.delimiter, [';', null, ','][index]);
      final import = convertTable(
        sheet,
        detectMapping(sheet),
        german: index < 2,
      );
      expect(import.rows, hasLength(6));
      expect(import.errorCount, 0, reason: file.name);
    }
  });

  testWidgets('the pool export names what a table cannot hold and reads '
      'back', (tester) async {
    await openPool(tester);
    await tableMenu(tester, 'Als CSV-Tabelle exportieren');
    expect(find.byKey(const ValueKey('table-export-notes')), findsOneWidget);
    expect(find.textContaining('Wer singt das?'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('table-export-confirm')));
    await tester.pumpAndSettle();
    final file = saved.single;
    expect(file.name, startsWith('fragenpool'));
    expect(file.name, endsWith('.csv'));
    final sheet = readTableFile(file.bytes);
    expect(sheet.encoding, TableEncoding.utf8WithBom);
    final import = convertTable(sheet, detectMapping(sheet), german: true);
    expect(import.errorCount, 0);
    expect(import.rows.single.question!.prompt, 'Ist Paris groß?');
    expect(import.rows.single.tags, ['Geografie']);
  });

  testWidgets('the assistant speaks English too', (tester) async {
    pick('fragen_fehler.csv', _fixture('fragen_fehler.csv'));
    await openPool(tester, locale: const Locale('en'));
    await tableMenu(tester, 'Import questions from a table');
    await tester.tap(find.byKey(const ValueKey('table-pick')));
    await tester.pumpAndSettle();
    expect(find.text('Import 3 questions'), findsOneWidget);
    expect(find.textContaining('Row 3 · Error'), findsOneWidget);
    // No German sentence is left in the preview.
    final texts = tester
        .widgetList<Text>(
          find.descendant(
            of: find.byType(TableImportPage),
            matching: find.byType(Text),
          ),
        )
        .map((text) => text.data ?? '')
        .where(
          (text) =>
              RegExp(r'\b(Die|Der|Das|ist|Spalte|Zeile|Lösung|fehlt|nicht)\b')
                  .hasMatch(text),
        )
        // What the file itself says stays as written.
        .where(
          (text) =>
              !text.contains('?') &&
              !text.contains('“') &&
              !text.startsWith('Column '),
        )
        .toList();
    expect(texts, isEmpty);
  });

  testWidgets('a quiz takes questions from a table as one step', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    pick('questions_comma_utf8.csv', _fixture('questions_comma_utf8.csv'));
    final quizzes = InMemoryQuizRepository();
    var next = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: QuizEditorPage(
          repository: quizzes,
          quiz: Quiz(
            id: 'quiz',
            name: 'Tabelle',
            description: 'Test',
            category: 'Test',
            createdAt: DateTime.utc(2026),
            updatedAt: DateTime.utc(2026),
            questions: const [
              TrueFalseQuestion(
                id: 'id1',
                prompt: 'Schon da?',
                correctAnswer: true,
              ),
            ],
          ),
          // Collides with the question already there once.
          createId: () => 'id${next++}',
        ),
      ),
    );
    await tester.pumpAndSettle();
    final button = find.byKey(const ValueKey('add-from-table'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('table-pick')));
    await tester.pumpAndSettle();
    expect(find.text('6 Fragen importieren'), findsOneWidget);
    // Tags and difficulty have no place in a quiz, and the rows say so.
    expect(
      find.textContaining('Tags und Schwierigkeit gibt es nur im Fragenpool'),
      findsWidgets,
    );
    await tester.tap(find.byKey(const ValueKey('table-import')));
    await tester.pumpAndSettle();
    expect(find.text('6 Fragen importiert.'), findsOneWidget);
    // The notice lies over the save button.
    ScaffoldMessenger.of(tester.element(find.byType(Scaffold).first))
        .removeCurrentSnackBar();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save quiz'));
    await tester.pumpAndSettle();
    final quiz = (await quizzes.loadAll()).single;
    expect(quiz.questions, hasLength(7));
    expect(quiz.questions.map((q) => q.id).toSet(), hasLength(7));
    expect(quiz.validationErrors(), isEmpty);
    expect(tester.takeException(), isNull);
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
