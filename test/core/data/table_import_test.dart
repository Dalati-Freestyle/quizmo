/// Table import (#105): CSV and Excel files become questions, row by row,
/// with every problem reported and nothing guessed.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/table/question_table.dart';
import 'package:quizmo/core/data/table/question_table_export.dart';
import 'package:quizmo/core/data/table/table_file.dart';
import 'package:quizmo/core/engine/scoring_rules.dart';
import 'package:quizmo/core/models/models.dart';

Uint8List _fixture(String name) =>
    File('test/fixtures/table/$name').readAsBytesSync();

Uint8List _utf8(String text) => utf8.encode(text);

TableImport _import(
  Uint8List bytes, {
  bool german = true,
  Set<String> existing = const {},
  bool snowflake = false,
  bool poolMetadata = true,
  TableMapping? mapping,
}) {
  final sheet = readTableFile(bytes);
  return convertTable(
    sheet,
    mapping ?? detectMapping(sheet),
    german: german,
    existing: existing,
    snowflake: snowflake,
    poolMetadata: poolMetadata,
  );
}

TableImportRow _rowOf(TableImport import, int number) =>
    import.rows.singleWhere((row) => row.number == number);

/// The error texts of row [number], placeholders filled in.
List<String> _errors(TableImport import, int number) => [
  for (final issue in _rowOf(import, number).errors)
    issue.message.replaceAllMapped(RegExp(r'\{(\d+)\}'), (match) {
      final argument = issue.arguments[int.parse(match[1]!)];
      return switch (argument) {
        TableField(:final german) => german,
        TableKind(:final german) => german,
        _ => '$argument',
      };
    }),
];

const _header =
    'Typ;Frage;Antwort A;Antwort B;Antwort C;Antwort D;Antwort E;Antwort F;'
    'Lösung;Zeitlimit (Sekunden);Punkte;Kategorie;Tags;Schwierigkeit;Admin-Notiz';

/// A German table with [rows] below the template's header.
Uint8List _table(List<String> rows) => _utf8('$_header\n${rows.join('\n')}\n');

void main() {
  group('CSV', () {
    List<List<String>> cells(String text, [String delimiter = ';']) => [
      for (final row in parseCsv(text, delimiter))
        [for (final cell in row.cells) (cell as TextCell).text],
    ];

    test('quoted fields keep separators, quotes and line breaks', () {
      expect(cells('a;"b;c";"say ""hi""";"line 1\r\nline 2"\r\nx;;y;\r\n'), [
        ['a', 'b;c', 'say "hi"', 'line 1\nline 2'],
        ['x', '', 'y', ''],
      ]);
    });

    test('every line end works and a last line needs none', () {
      expect(cells('a,b\nc,d\re,f\r\ng,h', ','), [
        ['a', 'b'],
        ['c', 'd'],
        ['e', 'f'],
        ['g', 'h'],
      ]);
    });

    test('a quotation mark inside an unquoted field is just a character', () {
      expect(cells('5" Diskette;Wer schrieb "Faust"?'), [
        ['5" Diskette', 'Wer schrieb "Faust"?'],
      ]);
    });

    test('rows count as a spreadsheet counts them', () {
      final rows = parseCsv('a\n"two\nlines"\nc\n', ';');
      expect(rows.map((row) => row.number), [1, 2, 3]);
    });

    test('broken quoting marks the row instead of repairing it', () {
      final rows = parseCsv('ok;1\n"a"b;2\n"open;3\nnever;4\n', ';');
      expect(rows.map((row) => row.problem), [
        null,
        RowProblem.textAfterQuote,
        RowProblem.unterminatedQuote,
      ]);
    });

    test('the separator is detected, quotes respected', () {
      expect(detectDelimiter('a;b;c\n"x,y,z,1,2";2;3\n'), ';');
      expect(detectDelimiter('a,b,c\n"x;y;z;1;2",2,3\n'), ',');
      expect(detectDelimiter('a\tb\tc\n1\t2\t3\n'), '\t');
      expect(detectDelimiter('a|b\n1|2\n'), '|');
      expect(detectDelimiter('only one column\nhere\n'), isNull);
    });

    test('an Excel "sep=" line decides and is no row', () {
      const text = 'sep=|\r\na|b,c\r\n1|2\r\n';
      expect(detectDelimiter(text), '|');
      final sheet = readCsv(_utf8(text));
      expect(sheet.delimiter, '|');
      expect(sheet.rows.first.number, 1);
      expect(sheet.rows.first.cells, const [TextCell('a'), TextCell('b,c')]);
    });

    test('empty rows are counted, not kept', () {
      final sheet = readCsv(_utf8('a;b\n;\n\n1;2\n'));
      expect(sheet.rows.map((row) => row.number), [1, 4]);
      expect(sheet.emptyRows, 2);
    });
  });

  group('encoding', () {
    const text =
        'Frage;Lösung\nWie heißt „Köln“ auf Französisch?;Cologne – €\n';

    test('UTF-8 with and without byte order mark', () {
      expect(decodeTableText(_utf8(text)), (
        text: text,
        encoding: TableEncoding.utf8,
      ));
      expect(
        decodeTableText(Uint8List.fromList([0xEF, 0xBB, 0xBF, ..._utf8(text)])),
        (text: text, encoding: TableEncoding.utf8WithBom),
      );
    });

    test('UTF-16 with a mark and without', () {
      Uint8List utf16(String value, {required bool little, bool mark = true}) {
        final bytes = BytesBuilder();
        if (mark) bytes.add(little ? [0xFF, 0xFE] : [0xFE, 0xFF]);
        for (final unit in value.codeUnits) {
          bytes.add(
            little ? [unit & 0xFF, unit >> 8] : [unit >> 8, unit & 0xFF],
          );
        }
        return bytes.toBytes();
      }

      for (final little in [true, false]) {
        expect(decodeTableText(utf16(text, little: little)), (
          text: text,
          encoding: TableEncoding.utf16,
        ));
      }
      expect(
        decodeTableText(utf16('Typ;Frage\n', little: true, mark: false)).text,
        'Typ;Frage\n',
      );
    });

    test('Windows-1252 is recognised when everything is plausible', () {
      // ö, ß, „, “, ü, é, –, €
      final bytes = Uint8List.fromList([
        ...ascii.encode('L'),
        0xF6,
        ...ascii.encode('sung;hei'),
        0xDF,
        ...ascii.encode('t '),
        0x84,
        ...ascii.encode('K'),
        0xF6,
        ...ascii.encode('ln'),
        0x93,
        ...ascii.encode(' '),
        0x96,
        ...ascii.encode(' 5 '),
        0x80,
      ]);
      expect(decodeTableText(bytes), (
        text: 'Lösung;heißt „Köln“ – 5 €',
        encoding: TableEncoding.windows1252,
      ));
    });

    test('other code pages are refused instead of garbled', () {
      // "Lösung" in Mac Roman (ö = 0x9A) and in DOS code page 850 (ö = 0x94).
      for (final umlaut in [0x9A, 0x94]) {
        expect(
          () => decodeTableText(
            Uint8List.fromList([
              ...ascii.encode('L'),
              umlaut,
              ...ascii.encode('sung'),
            ]),
          ),
          throwsA(
            isA<TableFileException>().having(
              (e) => e.message,
              'message',
              contains('Zeichensatz'),
            ),
          ),
        );
      }
      // An undefined byte of the code page.
      expect(
        () => decodeTableText(Uint8List.fromList([0x41, 0x81, 0x42])),
        throwsA(isA<TableFileException>()),
      );
    });

    test('a wrong byte order mark and binary data are refused', () {
      expect(
        () => decodeTableText(Uint8List.fromList([0xEF, 0xBB, 0xBF, 0xFF])),
        throwsA(isA<TableFileException>()),
      );
      expect(
        () => readTableFile(Uint8List.fromList([1, 2, 3, 0, 0, 7, 0xFF])),
        throwsA(isA<TableFileException>()),
      );
      expect(
        () => readTableFile(Uint8List(0)),
        throwsA(isA<TableFileException>()),
      );
    });
  });

  group('numbers', () {
    test('are read as people write them', () {
      const values = {
        '1500': 1500.0,
        '1,5': 1.5,
        '1.5': 1.5,
        '-0,25': -0.25,
        '+3': 3.0,
        '0.125': 0.125,
        '1.234,56': 1234.56,
        '1,234.56': 1234.56,
        '1.234.567': 1234567.0,
        '1 500': 1500.0,
        "1'234'567,5": 1234567.5,
        '12.5000': 12.5,
        '1234,567': 1234.567,
        '−5': -5.0,
      };
      for (final MapEntry(key: text, value: expected) in values.entries) {
        expect(parseTableNumber(text).value, expected, reason: text);
      }
    });

    test('a number that reads two ways is never decided', () {
      for (final text in ['1.500', '1,500', '12,345', '-999.000']) {
        expect(parseTableNumber(text), (
          value: null,
          ambiguous: true,
        ), reason: text);
      }
    });

    test('everything else is no number', () {
      for (final text in ['', 'zehn', '1e6', '5 km', '1.2.3', '1,23,4', '5.']) {
        expect(parseTableNumber(text), (
          value: null,
          ambiguous: false,
        ), reason: text);
      }
    });

    test('written numbers are read back exactly', () {
      for (final value in [
        0.0,
        1500.0,
        1.5,
        -0.25,
        1.234,
        123.456,
        1e-7,
        1e15,
      ]) {
        for (final german in [true, false]) {
          final text = tableNumberText(value, german: german)!;
          expect(parseTableNumber(text).value, value, reason: text);
        }
      }
      expect(tableNumberText(1.234, german: true), '1,2340');
      expect(tableNumberText(1e300, german: true), isNotNull);
    });
  });

  group('formula injection', () {
    test('dangerous cells are neutralised and read back as written', () {
      const cells = [
        '=1+1',
        '+49 30 123',
        '-abc',
        '@SUM(A1)',
        "'=already",
        "''-twice",
        '\tTab',
        '=HYPERLINK("http://evil.example";"x")',
        '-5',
        '+3,5',
        'harmlos',
        "'nur ein Apostroph",
      ];
      for (final cell in cells) {
        final safe = neutralizeCell(cell);
        expect(restoreCell(safe), cell, reason: cell);
        if (!RegExp(r'^[+-]\d').hasMatch(cell)) {
          expect(safe, isNot(matches(RegExp(r'^[=+\-@\t\r]'))), reason: cell);
        }
      }
      // Plain signed numbers stay numbers.
      expect(neutralizeCell('-5'), '-5');
      expect(neutralizeCell('+3,5'), '+3,5');
      expect(neutralizeCell('-5+cmd'), "'-5+cmd");
    });

    test('a written file holds no cell a spreadsheet would run', () {
      final bytes = encodeCsv([
        ['=1+1', 'a;b', 'say "hi"', ' padded ', 'two\nlines'],
      ]);
      expect(bytes.sublist(0, 3), [0xEF, 0xBB, 0xBF]);
      expect(
        utf8.decode(bytes.sublist(3)),
        '\'=1+1;"a;b";"say ""hi""";" padded ";"two\nlines"\r\n',
      );
    });
  });

  group('sample files', () {
    // The same workbook, saved by a German Excel in three formats.
    for (final name in [
      'fragen_excel.xlsx',
      'fragen_excel_utf8_bom.csv',
      'fragen_excel_ansi.csv',
    ]) {
      test('$name from a German Excel', () {
        final bytes = _fixture(name);
        final sheet = readTableFile(bytes);
        if (name.endsWith('.xlsx')) {
          expect(sheet.source, TableSource.xlsx);
          expect(sheet.sheetName, 'Fragen');
          expect(sheet.sheetCount, 2);
        } else {
          expect(sheet.delimiter, ';');
          expect(
            sheet.encoding,
            name.contains('ansi')
                ? TableEncoding.windows1252
                : TableEncoding.utf8WithBom,
          );
        }
        // A workbook does not even store the empty row.
        expect(sheet.emptyRows, name.endsWith('.xlsx') ? 0 : 1);
        final mapping = detectMapping(sheet);
        expect(mapping.columns.keys.toSet(), TableField.values.toSet());

        final import = convertTable(sheet, mapping, german: true);
        expect(import.rows.map((row) => row.number), [
          2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 14, //
        ]);
        expect(
          [
            for (final row in import.rows)
              if (!row.isValid) row.number,
          ],
          [10, 11, 12],
        );

        final choice = _rowOf(import, 2).question! as MultipleChoiceQuestion;
        expect(
          choice.prompt,
          'Welche Stadt ist die Hauptstadt von Österreich?',
        );
        expect(choice.options.map((option) => option.label), [
          'Zürich',
          'Wien',
          'München',
          'Köln',
        ]);
        expect(choice.solutionLabel, 'Wien');
        expect(choice.allowMultipleAnswers, isFalse);
        expect(choice.timeLimit, const Duration(seconds: 30));
        expect(choice.scoringRule, const FixedPointsRule());
        expect(choice.category, 'Geografie');
        expect(choice.adminNotes, 'Größte Stadt: Wien');
        expect(_rowOf(import, 2).tags, ['Hauptstädte', 'Europa']);
        expect(_rowOf(import, 2).difficulty, PoolDifficulty.medium);

        // A truth value of Excel (`WAHR` in the CSV files).
        final truth = _rowOf(import, 3).question! as TrueFalseQuestion;
        expect(truth.correctAnswer, isTrue);
        expect(truth.timeLimit, const Duration(seconds: 20));

        // Separator, quotation marks and a line break inside one cell.
        final text = _rowOf(import, 4).question! as ShortAnswerQuestion;
        expect(
          markdownToPlain(text.prompt),
          'Wer schrieb „Faust“; das "Hauptwerk"?\nBitte nur den Nachnamen.',
        );
        expect(text.acceptedAnswers, ['Goethe', 'Johann Wolfgang von Goethe']);
        expect(text.scoringRule, const FixedPointsRule(correctPoints: 15));
        // No time limit given: the default of the model.
        expect(text.timeLimit, kTableDefaultTimeLimit);

        final estimate = _rowOf(import, 5).question! as EstimationQuestion;
        expect(estimate.correctValue, 2962);
        expect(estimate.unit, 'm');
        expect((estimate.minAccepted, estimate.maxAccepted), (2950, 2970));
        expect(
          (_rowOf(import, 6).question! as EstimationQuestion).correctValue,
          1.5,
        );

        final ordering = _rowOf(import, 7).question! as OrderingQuestion;
        expect(ordering.solutionLabel, 'Maus → Hund → Elefant');
        expect(ordering.hasTimeLimit, isFalse);

        // Numbers of the sheet as answer texts.
        final select = _rowOf(import, 8).question! as MultipleChoiceQuestion;
        expect(select.options.map((option) => option.label), [
          '2',
          '9',
          '11',
          '15',
        ]);
        expect(select.allowMultipleAnswers, isTrue);
        expect(select.solutionLabel, '2 / 11');

        // A text that starts like a formula stays text.
        expect(
          (_rowOf(import, 9).question! as ShortAnswerQuestion).acceptedAnswers,
          ['=2'],
        );

        expect(_errors(import, 10).single, contains('Der Typ „Buzzer“ lässt'));
        expect(_errors(import, 11), ['Die Lösung fehlt.']);
        // A date: an error in the workbook, no number in the CSV files.
        expect(
          _errors(import, 12).single,
          name.endsWith('.xlsx')
              ? contains('als Datum oder Uhrzeit formatiert')
              : 'Spalte „Lösung“: „01.03.2024“ ist keine Zahl.',
        );
        expect(
          (_rowOf(import, 14).question! as TrueFalseQuestion).correctAnswer,
          isFalse,
        );
      });
    }

    test('the three Excel files yield the same questions', () {
      final results = [
        for (final name in [
          'fragen_excel.xlsx',
          'fragen_excel_utf8_bom.csv',
          'fragen_excel_ansi.csv',
        ])
          _import(_fixture(name)),
      ];
      for (final other in results.skip(1)) {
        expect(
          [for (final row in other.rows) (row.question, row.tags.join('|'))],
          [
            for (final row in results.first.rows)
              (row.question, row.tags.join('|')),
          ],
        );
      }
    });

    test('comma separated UTF-8 without mark, English headers', () {
      final sheet = readTableFile(_fixture('questions_comma_utf8.csv'));
      expect(sheet.delimiter, ',');
      expect(sheet.encoding, TableEncoding.utf8);
      final import = convertTable(sheet, detectMapping(sheet), german: false);
      expect(import.errorCount, 0);
      expect(import.rows, hasLength(6));

      final choice = import.rows[0].question! as MultipleChoiceQuestion;
      expect(choice.prompt, 'Which city is called "the Big Apple", and why?');
      // The solution names an answer by its text.
      expect(choice.solutionLabel, 'New York, NY');
      expect(choice.options.first.label, 'Zürich');
      expect(choice.scoringRule, const FixedPointsRule(correctPoints: 20));
      expect(choice.adminNotes, 'Line one\nline two');
      expect(import.rows[0].tags, ['cities', 'USA']);

      expect(import.rows[1].tags, ['animals', 'sea']);
      final text = import.rows[2].question! as ShortAnswerQuestion;
      expect(text.prompt, 'Who wrote "Hamlet"?');
      expect(text.hasTimeLimit, isFalse);
      // Plain text stays plain: no accidental emphasis.
      expect(text.adminNotes, isNot('*not* bold'));
      expect(markdownToPlain(text.adminNotes), '*not* bold');
      expect(
        markdownRuns(text.adminNotes).any((run) => run.style.italic),
        isFalse,
      );
      expect(
        (import.rows[3].question! as EstimationQuestion).correctValue,
        8849,
      );
      expect(
        (import.rows[4].question! as OrderingQuestion).solutionLabel,
        'Mouse → Dog → Elephant',
      );
      expect(
        (import.rows[5].question! as MultipleChoiceQuestion).solutionOptionIds,
        ['a', 'c'],
      );
    });

    test('faulty rows are reported one by one and block nothing', () {
      final import = _import(_fixture('fragen_fehler.csv'));
      expect(
        [
          for (final row in import.rows)
            if (row.isValid) row.number,
        ],
        [2, 19, 20, 21],
      );
      expect(import.newCount, 3);
      expect(import.duplicateCount, 1);
      expect(_rowOf(import, 21).duplicate, TableDuplicate.earlierRow);
      expect(_rowOf(import, 21).duplicateOfRow, 20);
      expect(import.errorCount, 17);

      expect(_errors(import, 3), ['Die Lösung fehlt.']);
      expect(_errors(import, 4), [
        'Die Lösung nennt Antwort D, aber diese Spalte ist leer.',
      ]);
      expect(_errors(import, 5), [
        'Die Lösung „A“ ist mehrdeutig: als Buchstabe meint sie Antwort A, als Text Antwort B.',
      ]);
      expect(_errors(import, 6), [
        'Mindestens zwei Antworten angeben (Antwort A bis F).',
      ]);
      expect(_errors(import, 7).single, startsWith('Die Lösung „vielleicht“'));
      expect(_errors(import, 8), [
        'Die Spalte „Antwort A“ wird beim Typ „Wahr/Falsch“ nicht verwendet, enthält aber „Ja“.',
        'Die Spalte „Antwort B“ wird beim Typ „Wahr/Falsch“ nicht verwendet, enthält aber „Nein“.',
      ]);
      expect(_errors(import, 9).single, contains('„1.500“ ist mehrdeutig'));
      expect(_errors(import, 10), [
        'Spalte „Lösung“: „etwa zehn“ ist keine Zahl.',
      ]);
      expect(_errors(import, 11).single, contains('jede ausgefüllte Antwort'));
      expect(
        _errors(import, 12).single,
        startsWith('Der Typ „Zuordnung“ lässt sich noch nicht'),
      );
      expect(
        _errors(import, 13).single,
        startsWith('Unbekannter Typ „Quatsch“'),
      );
      expect(_errors(import, 14), ['Der Typ fehlt.']);
      expect(_errors(import, 15), ['Der Fragetext fehlt.']);
      expect(_errors(import, 16), [
        'Spalte „Zeitlimit (Sekunden)“: „bald“ ist keine ganze Zahl von Sekunden (0 = ohne Zeitlimit, höchstens 86400).',
        'Spalte „Punkte“: „viele“ ist keine ganze Punktzahl von 0 bis 1000000.',
        'Spalte „Schwierigkeit“: „unmöglich“ ist keine bekannte Schwierigkeit (möglich: einfach, mittel, schwer).',
      ]);
      expect(
        _errors(import, 17).first,
        startsWith(
          'Die Zeile hat Inhalt in Spalte P, die Kopfzeile aber nur 15',
        ),
      );
      expect(
        _errors(import, 18).single,
        startsWith('Nach einem schließenden Anführungszeichen'),
      );
      expect(
        _errors(import, 22).single,
        startsWith('Ein Anführungszeichen wird nicht geschlossen'),
      );
    });
  });

  group('rows', () {
    test('a solution is never guessed', () {
      final import = _table([
        // The text of an answer, in other letters' clothing.
        'Multiple Choice;Welcher Buchstabe?;A;B;C;D;;;C;;;;;;',
        'Multiple Choice;Doppelte Texte?;Ja;Ja;Nein;;;;Ja;;;;;;',
        'Multiple Choice;Doppelt genannt?;Ja;Nein;;;;;A, A;;;;;;',
        'Multiple Choice;Bereich?;Ja;Nein;Hm;;;;A-C;;;;;;',
        'Sortieren;Ohne Lösung?;Eins;Zwei;;;;;;;;;;;',
        'Wahr/Falsch;Zahl als Lösung?;;;;;;;1;;;;;;',
        'Schätzfrage;Nur eine Grenze?;km;5;;;;;7;;;;;;',
        'Schätzfrage;Ziel außerhalb?;;8;9;;;;7;;;;;;',
      ]);
      final result = _import(import);
      // Every answer is its own letter: letter and text agree.
      expect(
        (_rowOf(result, 2).question! as MultipleChoiceQuestion).solutionLabel,
        'C',
      );
      expect(
        _errors(result, 3).single,
        contains('in mehreren Antworten (A, B)'),
      );
      expect(
        _errors(result, 4).single,
        contains('nennt eine Antwort mehrfach'),
      );
      expect(_errors(result, 5).single, contains('weder ein Buchstabe'));
      expect(_errors(result, 6), ['Die Lösung fehlt.']);
      expect(_errors(result, 7).single, contains('weder Wahr noch Falsch'));
      expect(
        _errors(result, 8).single,
        contains('Antwort B (von) und Antwort C'),
      );
      // The model's own validation, reused.
      expect(_errors(result, 9), [
        'Der Zielwert muss im gültigen Bereich liegen.',
      ]);
    });

    test('an empty cell is the default, a wrong one an error', () {
      final result = _import(
        _table([
          'Kurzantwort;Standard?;;;;;;;Ja;;;;;;',
          'Kurzantwort;Ohne Limit?;;;;;;;Ja;0;0;;;;',
          'Kurzantwort;Negativ?;;;;;;;Ja;-5;;;;;',
          'Kurzantwort;Komma?;;;;;;;Ja;1,5;2.5;;;;',
        ]),
      );
      final standard = _rowOf(result, 2).question!;
      expect(standard.timeLimit, const Duration(seconds: 30));
      expect(standard.scoringRule, const FixedPointsRule(correctPoints: 10));
      expect(standard.category, isNull);
      expect(standard.adminNotes, '');
      expect(_rowOf(result, 2).difficulty, isNull);
      expect(_rowOf(result, 2).tags, isEmpty);
      final open = _rowOf(result, 3).question!;
      expect(open.hasTimeLimit, isFalse);
      expect(open.scoringRule, const FixedPointsRule(correctPoints: 0));
      expect(_errors(result, 4), hasLength(1));
      expect(_errors(result, 5), hasLength(2));
    });

    test('plain text is escaped so that it looks as typed', () {
      final result = _import(
        _table([
          'Kurzantwort;Was ist 2*3*4 und was heißt <b>?;;;;;;;24;;;;;;# keine Überschrift',
        ]),
      );
      final question = _rowOf(result, 2).question!;
      expect(
        markdownToPlain(question.prompt),
        'Was ist 2*3*4 und was heißt <b>?',
      );
      expect(
        markdownRuns(question.prompt).every((run) => !run.style.italic),
        isTrue,
      );
      expect(markdownToPlain(question.adminNotes), '# keine Überschrift');
      expect(markdownRuns(question.adminNotes).single.style.heading, 0);
    });

    test('headers are found in German and English, in any order', () {
      final sheet = readTableFile(
        _utf8(
          'Question,Correct answer,Option 1,Option 2,Kind,Topic,Level,Seconds,Unbekannt\n'
          'Yes?,A,Yes,No,MC,Test,hard,10,ignored\n',
        ),
      );
      final mapping = detectMapping(sheet);
      expect(mapping.columns, {
        TableField.question: 0,
        TableField.solution: 1,
        TableField.answerA: 2,
        TableField.answerB: 3,
        TableField.type: 4,
        TableField.category: 5,
        TableField.difficulty: 6,
        TableField.timeLimit: 7,
      });
      final import = convertTable(sheet, mapping, german: false);
      expect(import.rows.single.isValid, isTrue);
      expect(import.rows.single.difficulty, PoolDifficulty.hard);
    });

    test('without the needed columns nothing is converted', () {
      final sheet = readTableFile(_utf8('Frage;Antwort\nWer?;Ich\n'));
      final mapping = detectMapping(sheet);
      expect(mapping.columns, {TableField.question: 0, TableField.solution: 1});
      expect(mapping.problems, hasLength(1));
      expect(convertTable(sheet, mapping, german: true).rows, isEmpty);
      // The user picks one kind for every row.
      final fixed = mapping.copyWith(fixedKind: TableKind.shortAnswer);
      expect(fixed.problems, isEmpty);
      final import = convertTable(sheet, fixed, german: true);
      expect(
        (import.rows.single.question! as ShortAnswerQuestion).acceptedAnswers,
        ['Ich'],
      );
    });

    test('a table without header row and a reassigned column', () {
      final sheet = readTableFile(_utf8('Wer?;Ich\nWas?;Das\n'));
      var mapping = const TableMapping(
        hasHeader: false,
        fixedKind: TableKind.shortAnswer,
      ).assign(TableField.question, 0).assign(TableField.solution, 1);
      expect(convertTable(sheet, mapping, german: true).rows, hasLength(2));
      // A column belongs to one field only.
      mapping = mapping.assign(TableField.category, 1);
      expect(mapping.columns.containsKey(TableField.solution), isFalse);
    });

    test('questions already at the destination are marked, not dropped', () {
      final bytes = _table(['Wahr/Falsch;Schon da?;;;;;;;wahr;;;;;;']);
      final first = _import(bytes).rows.single;
      final again = _import(
        bytes,
        existing: {QuestionPool.contentSignature(first.question!)},
      );
      expect(again.rows.single.duplicate, TableDuplicate.existing);
      expect(again.newCount, 0);
      expect(again.chosen(includeDuplicates: false), isEmpty);
      expect(again.chosen(includeDuplicates: true), hasLength(1));
    });

    test('a quiz has no tags and says so; Biggest Snowflake no solutions', () {
      final bytes = _table([
        'Wahr/Falsch;Stimmt das?;;;;;;;wahr;;;;Tag;schwer;',
        'Kurzantwort;Wer?;;;;;;;Ich;;;;;;',
      ]);
      final quiz = _import(bytes, poolMetadata: false);
      expect(_rowOf(quiz, 2).tags, isEmpty);
      expect(_rowOf(quiz, 2).difficulty, isNull);
      expect(
        _rowOf(quiz, 2).notes.single.message,
        contains('nur im Fragenpool'),
      );
      expect(_rowOf(quiz, 3).notes, isEmpty);

      final snowflake = _import(bytes, poolMetadata: false, snowflake: true);
      expect(_rowOf(snowflake, 2).question!.hasSolution, isFalse);
      expect(_rowOf(snowflake, 2).notes, hasLength(2));
      expect(
        _errors(snowflake, 3).single,
        contains('in Biggest Snowflake nicht spielbar'),
      );
    });
  });

  group('workbooks', () {
    test('written cells are read back with their types', () {
      const rows = [
        [TextCell('Text'), NumberCell(1.5), BoolCell(true)],
        [
          TextCell.empty,
          TextCell('<&> "quoted"\nzweite Zeile'),
          NumberCell(-3),
        ],
        [TextCell('=1+1'), TextCell(' Rand '), BoolCell(false)],
      ];
      final sheet = readTableFile(encodeXlsx(rows, sheetName: 'Fragen & mehr'));
      expect(sheet.source, TableSource.xlsx);
      expect(sheet.sheetName, 'Fragen & mehr');
      expect([for (final row in sheet.rows) row.cells], rows);
    });

    test('rich text, formula results, gaps and missing references', () {
      final archive = Archive();
      void add(String name, String xml) =>
          archive.addFile(ArchiveFile.bytes(name, utf8.encode(xml)));
      add(
        'xl/workbook.xml',
        '<workbook xmlns:r="r"><sheets>'
            '<sheet name="Eins" sheetId="7" r:id="rId9"/></sheets></workbook>',
      );
      add(
        'xl/_rels/workbook.xml.rels',
        '<Relationships><Relationship Id="rId9" Target="worksheets/eins.xml"/>'
            '</Relationships>',
      );
      add(
        'xl/sharedStrings.xml',
        '<sst><si><r><t>fett</t></r><r><t xml:space="preserve"> und normal</t></r>'
            '<rPh><t>ignoriert</t></rPh></si>'
            '<si><t>Zeile_x000D__x000A_zwei</t></si></sst>',
      );
      add(
        'xl/worksheets/eins.xml',
        '<worksheet><sheetData>'
            '<row r="3"><c r="B3" t="s"><v>0</v></c><c r="E3" t="s"><v>1</v></c></row>'
            '<row><c t="str"><f>A1&amp;"x"</f><v>Ergebnis</v></c><c><v>42</v></c>'
            '<c t="e"><v>#DIV/0!</v></c><c t="n"/></row>'
            '</sheetData></worksheet>',
      );
      final sheet = readXlsx(ZipEncoder().encodeBytes(archive));
      expect(sheet.rows.map((row) => row.number), [3, 4]);
      expect(sheet.rows[0].cells, const [
        TextCell.empty,
        TextCell('fett und normal'),
        TextCell.empty,
        TextCell.empty,
        TextCell('Zeile\nzwei'),
      ]);
      expect(sheet.rows[1].cells, const [
        TextCell('Ergebnis'),
        NumberCell(42),
        UnreadableCell(CellProblem.formulaError, '#DIV/0!'),
      ]);
    });

    test('what is no workbook is refused with a reason', () {
      // An old .xls file (or an encrypted workbook).
      expect(
        () => readTableFile(
          Uint8List.fromList([
            0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1, 0, 0, //
          ]),
        ),
        throwsA(
          isA<TableFileException>().having(
            (e) => e.message,
            'message',
            contains('.xls'),
          ),
        ),
      );
      // A zip that is no workbook, and a broken one.
      final other = Archive()
        ..addFile(ArchiveFile.bytes('mimetype', utf8.encode('text/plain')));
      expect(
        () => readTableFile(ZipEncoder().encodeBytes(other)),
        throwsA(isA<TableFileException>()),
      );
      expect(
        () => readTableFile(Uint8List.fromList([0x50, 0x4B, 3, 4, 9, 9, 9])),
        throwsA(isA<TableFileException>()),
      );
    });
  });

  group('template and export', () {
    test('the template imports without a single error', () {
      for (final german in [true, false]) {
        final template = questionTableTemplate(german: german);
        for (final bytes in [
          encodeCsv(template, delimiter: german ? ';' : ','),
          encodeXlsx(tableTextCells(template)),
        ]) {
          final import = _import(bytes, german: german);
          expect(import.rows, hasLength(TableKind.values.length));
          expect(import.errorCount, 0);
          expect(
            import.rows.map((row) => row.kind).toSet(),
            TableKind.values.toSet(),
          );
          expect(import.rows.every((row) => row.tags.isNotEmpty), isTrue);
        }
      }
    });

    test('exported questions come back the same', () {
      final first = _import(_fixture('fragen_excel.xlsx'));
      final questions = [
        for (final row in first.chosen(includeDuplicates: true))
          (question: row.question!, tags: row.tags, difficulty: row.difficulty),
      ];
      for (final german in [true, false]) {
        final export = exportQuestionTable(questions, german: german);
        expect(export.exported, questions.length);
        expect(export.skipped, isEmpty);
        expect(export.reduced, isEmpty);
        final second = _import(
          encodeCsv(export.rows, delimiter: german ? ';' : ','),
          german: german,
        );
        expect(second.errorCount, 0);
        expect(
          [
            for (final row in second.rows)
              (
                questionWithId(row.question!, 'x'),
                row.tags.join('|'),
                row.difficulty,
              ),
          ],
          [
            for (final item in questions)
              (
                questionWithId(item.question, 'x'),
                item.tags.join('|'),
                item.difficulty,
              ),
          ],
        );
      }
    });

    test('formula-like texts survive the round trip unharmed', () {
      final question = MultipleChoiceQuestion(
        id: 'q',
        prompt: escapeMarkdown('=SUMME(A1:A9) ergibt?'),
        options: const [
          AnswerOption(id: 'x', label: '+49 30 1234'),
          AnswerOption(id: 'y', label: '-abc'),
          AnswerOption(id: 'z', label: '@home'),
          AnswerOption(id: 'w', label: "'=schon mit Apostroph"),
        ],
        correctOptionId: 'y',
        scoringRule: const FixedPointsRule(),
        category: '=Kategorie',
        adminNotes: escapeMarkdown('-5+3'),
      );
      final export = exportQuestionTable([
        (question: question, tags: const ['+tag'], difficulty: null),
      ], german: true);
      final bytes = encodeCsv(export.rows);
      final written = readCsv(bytes).rows[1].cells;
      for (final cell in written) {
        expect((cell as TextCell).text, isNot(matches(RegExp(r'^[=+\-@]\D'))));
      }
      final back =
          _import(bytes).rows.single.question! as MultipleChoiceQuestion;
      expect(markdownToPlain(back.prompt), '=SUMME(A1:A9) ergibt?');
      expect(back.options.map((option) => option.label), [
        '+49 30 1234',
        '-abc',
        '@home',
        "'=schon mit Apostroph",
      ]);
      expect(back.solutionLabel, '-abc');
      expect(back.category, '=Kategorie');
      expect(markdownToPlain(back.adminNotes), '-5+3');
      expect(_import(bytes).rows.single.tags, ['+tag']);
    });

    test('what a table cannot hold is reported', () {
      final export = exportQuestionTable([
        (
          question: const BuzzerQuestion(id: 'b', prompt: 'Buzzer?'),
          tags: const <String>[],
          difficulty: null,
        ),
        (
          question: const TrueFalseQuestion(id: 't', prompt: 'Ohne Lösung?'),
          tags: const <String>[],
          difficulty: null,
        ),
        (
          question: MultipleChoiceQuestion(
            id: 'm',
            prompt: 'Sieben?',
            options: [
              for (var i = 0; i < 7; i++) AnswerOption(id: '$i', label: '$i'),
            ],
            correctOptionId: '0',
          ),
          tags: const <String>[],
          difficulty: null,
        ),
        (
          question: const ShortAnswerQuestion(
            id: 's',
            prompt: 'Mit **Fett** und Tempo?',
            acceptedAnswers: ['Ja'],
            scoringRule: SpeedBonusRule(),
            softTimeLimit: true,
            manualGrading: true,
            maxEdits: 2,
          ),
          tags: const ['a,b'],
          difficulty: PoolDifficulty.hard,
        ),
      ], german: true);
      expect(export.exported, 1);
      expect(export.skipped.map((note) => note.title), [
        'Buzzer?',
        'Ohne Lösung?',
        'Sieben?',
      ]);
      expect(
        export.skipped[1].reasons.single.message,
        'Die Frage hat keine Lösung.',
      );
      expect(export.reduced.single.title, 'Mit Fett und Tempo?');
      expect(export.reduced.single.reasons.map((reason) => reason.message), [
        'Manuelle Bewertung',
        'Fehlertoleranz',
        'Tempo-Bonus',
        'Weiches Zeitlimit',
        'Formatierung des Fragetexts',
        'Tags mit Komma oder Semikolon',
      ]);
    });
  });

  test('imported questions join the pool with their own metadata', () {
    final import = _import(_fixture('fragen_excel.xlsx'));
    final before = const QuestionPool().addAll(
      const [TrueFalseQuestion(id: 'table-row-2', prompt: 'Schon im Pool')],
      createId: () => 'table-row-2',
      now: DateTime.utc(2026),
    );
    var next = 0;
    final after = before.addEntries(
      [
        for (final row in import.chosen(includeDuplicates: false))
          (question: row.question!, tags: row.tags, difficulty: row.difficulty),
      ],
      createId: () => 'pool-${next++}',
      now: DateTime.utc(2026, 12),
      source: 'fragen_excel.xlsx',
    );
    expect(before.entries, hasLength(1));
    expect(after.entries, hasLength(10));
    expect(after.entries.map((entry) => entry.id).toSet(), hasLength(10));
    final added = after.entries[1];
    expect(added.id, 'pool-0');
    expect(added.tags, ['Hauptstädte', 'Europa']);
    expect(added.difficulty, PoolDifficulty.medium);
    expect(added.source, 'fragen_excel.xlsx');
    // The pool document still reads back.
    expect(QuestionPool.decode(after.encode()), after);
  });
}
