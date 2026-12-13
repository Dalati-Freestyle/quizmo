/// The table template and the export of questions into the table format
/// (#105), so that an exported pool can be edited in a spreadsheet and
/// imported again. What a table cannot hold is reported, never left out
/// silently.
library;

import '../../engine/scoring_rules.dart';
import '../../models/estimation_format.dart';
import '../../models/markdown_text.dart';
import '../../models/question.dart';
import '../../models/question_pool.dart';
import 'question_table.dart';
import 'table_data.dart';

/// A question with the metadata of its pool entry.
typedef TableQuestion = ({
  Question question,
  List<String> tags,
  PoolDifficulty? difficulty,
});

/// The header row in the order of the template.
List<String> questionTableHeader({required bool german}) => [
  for (final field in TableField.values) field.header(german: german),
];

List<String> _row(Map<TableField, String> cells) => [
  for (final field in TableField.values) cells[field] ?? '',
];

/// The template: the header and one example per kind.
List<List<String>> questionTableTemplate({required bool german}) {
  String kind(TableKind kind) => kind.written(german: german);
  List<String> row(
    TableKind type,
    String question,
    List<String> answers,
    String solution, {
    String seconds = '30',
    String category = '',
    String tags = '',
    String difficulty = '',
    String note = '',
  }) => _row({
    TableField.type: kind(type),
    TableField.question: question,
    for (final (index, answer) in answers.indexed)
      TableField.answers[index]: answer,
    TableField.solution: solution,
    TableField.timeLimit: seconds,
    TableField.points: '10',
    TableField.category: category,
    TableField.tags: tags,
    TableField.difficulty: difficulty,
    TableField.adminNote: note,
  });
  return [
    questionTableHeader(german: german),
    if (german) ...[
      row(
        TableKind.multipleChoice,
        'Welche Stadt ist die Hauptstadt von Australien?',
        ['Sydney', 'Canberra', 'Melbourne', 'Perth'],
        'B',
        category: 'Geografie',
        tags: 'Hauptstädte, Australien',
        difficulty: 'mittel',
        note: 'Sydney ist die größte Stadt, aber nicht die Hauptstadt.',
      ),
      row(
        TableKind.multipleSelect,
        'Welche dieser Zahlen sind Primzahlen?',
        ['2', '9', '11', '15'],
        'A, C',
        category: 'Mathematik',
        tags: 'Zahlen',
        difficulty: 'einfach',
      ),
      row(
        TableKind.trueFalse,
        'Ein Oktopus hat drei Herzen.',
        [],
        'Wahr',
        seconds: '20',
        category: 'Natur',
        tags: 'Tiere',
        difficulty: 'mittel',
      ),
      row(
        TableKind.shortAnswer,
        'Wer schrieb „Faust“?',
        ['Johann Wolfgang von Goethe', 'J. W. Goethe'],
        'Goethe',
        category: 'Literatur',
        tags: 'Klassiker',
        difficulty: 'einfach',
        note: 'Antwort A bis F: weitere Schreibweisen, die als richtig zählen.',
      ),
      row(
        TableKind.estimate,
        'Wie hoch ist die Zugspitze?',
        ['m', '2950', '2970'],
        '2962',
        seconds: '45',
        category: 'Geografie',
        tags: 'Berge',
        difficulty: 'schwer',
        note:
            'Antwort A: Einheit. Antwort B und C: Bereich, der voll zählt (von, bis); beide dürfen leer bleiben.',
      ),
      row(
        TableKind.ordering,
        'Sortiere die Tiere von klein nach groß.',
        ['Elefant', 'Maus', 'Hund'],
        'B, C, A',
        seconds: '0',
        category: 'Natur',
        tags: 'Tiere',
        difficulty: 'einfach',
        note: 'Zeitlimit 0 = ohne Zeitlimit.',
      ),
    ] else ...[
      row(
        TableKind.multipleChoice,
        'Which city is the capital of Australia?',
        ['Sydney', 'Canberra', 'Melbourne', 'Perth'],
        'B',
        category: 'Geography',
        tags: 'Capitals, Australia',
        difficulty: 'medium',
        note: 'Sydney is the largest city, but not the capital.',
      ),
      row(
        TableKind.multipleSelect,
        'Which of these numbers are prime?',
        ['2', '9', '11', '15'],
        'A, C',
        category: 'Maths',
        tags: 'Numbers',
        difficulty: 'easy',
      ),
      row(
        TableKind.trueFalse,
        'An octopus has three hearts.',
        [],
        'True',
        seconds: '20',
        category: 'Nature',
        tags: 'Animals',
        difficulty: 'medium',
      ),
      row(
        TableKind.shortAnswer,
        'Who wrote "Hamlet"?',
        ['William Shakespeare', 'W. Shakespeare'],
        'Shakespeare',
        category: 'Literature',
        tags: 'Classics',
        difficulty: 'easy',
        note: 'Answer A to F: further spellings that count as correct.',
      ),
      row(
        TableKind.estimate,
        'How high is Mount Everest?',
        ['m', '8840', '8860'],
        '8849',
        seconds: '45',
        category: 'Geography',
        tags: 'Mountains',
        difficulty: 'hard',
        note:
            'Answer A: unit. Answer B and C: range that scores fully (from, to); both may stay empty.',
      ),
      row(
        TableKind.ordering,
        'Sort the animals from small to large.',
        ['Elephant', 'Mouse', 'Dog'],
        'B, C, A',
        seconds: '0',
        category: 'Nature',
        tags: 'Animals',
        difficulty: 'easy',
        note: 'Time limit 0 = no time limit.',
      ),
    ],
  ];
}

/// [rows] as text cells for a workbook.
List<List<TableCell>> tableTextCells(List<List<String>> rows) => [
  for (final row in rows) [for (final cell in row) TextCell(cell)],
];

/// A question the export has something to say about.
final class TableExportNote {
  const TableExportNote(this.title, this.reasons);

  /// The question text, plain.
  final String title;
  final List<TableIssue> reasons;
}

/// The exported table and what it could not hold.
final class TableExport {
  const TableExport({
    required this.rows,
    required this.skipped,
    required this.reduced,
  });

  /// The header and one row per exported question.
  final List<List<String>> rows;

  /// Questions that are not in the table, each with the reason.
  final List<TableExportNote> skipped;

  /// Exported questions that lose something a table has no column for.
  final List<TableExportNote> reduced;

  int get exported => rows.length - 1;
}

bool _formatted(String markdown) => markdownRuns(markdown).any(
  (run) =>
      run.style.bold ||
      run.style.italic ||
      run.style.strike ||
      run.style.code ||
      run.style.quote ||
      run.style.heading != 0 ||
      run.style.link != null,
);

const _noSolution = TableIssue('Die Frage hat keine Lösung.');

String _letters(Iterable<int> indexes) =>
    indexes.map((index) => String.fromCharCode(0x41 + index)).join(', ');

/// Writes [questions] in the table format, in [german] or English words.
/// Importing the result yields the same questions again, apart from what
/// [TableExport.reduced] lists.
TableExport exportQuestionTable(
  Iterable<TableQuestion> questions, {
  required bool german,
}) {
  final rows = [questionTableHeader(german: german)];
  final skipped = <TableExportNote>[];
  final reduced = <TableExportNote>[];
  for (final (:question, :tags, :difficulty) in questions) {
    final title = markdownToPlain(question.prompt).trim();
    final losses = <TableIssue>[];
    final cells = <TableField, String>{};
    TableIssue? refusal;
    void answers(Iterable<String> texts) {
      for (final (index, text) in texts.indexed) {
        cells[TableField.answers[index]] = text;
      }
    }

    // What each kind writes into the answer and solution columns.
    final TableKind? kind;
    switch (question) {
      case MultipleChoiceQuestion(
        :final options,
        :final solutionOptionIds,
        :final allowMultipleAnswers,
      ):
        kind = allowMultipleAnswers
            ? TableKind.multipleSelect
            : TableKind.multipleChoice;
        if (!question.hasSolution || solutionOptionIds.isEmpty) {
          refusal = _noSolution;
        } else if (options.length > TableField.answers.length) {
          refusal = const TableIssue(
            'Die Frage hat mehr als sechs Antworten.',
          );
        } else {
          answers(options.map((option) => option.label));
          final indexes = [
            for (final id in solutionOptionIds)
              options.indexWhere((option) => option.id == id),
          ]..sort();
          cells[TableField.solution] = _letters(indexes);
        }
      case TrueFalseQuestion(:final correctAnswer):
        kind = TableKind.trueFalse;
        if (correctAnswer == null) {
          refusal = _noSolution;
        } else {
          cells[TableField.solution] = german
              ? (correctAnswer ? 'Wahr' : 'Falsch')
              : (correctAnswer ? 'True' : 'False');
        }
      case ShortAnswerQuestion(
        :final acceptedAnswers,
        :final manualGrading,
        :final maxEdits,
      ):
        kind = TableKind.shortAnswer;
        if (acceptedAnswers == null || acceptedAnswers.isEmpty) {
          refusal = _noSolution;
        } else if (acceptedAnswers.length > TableField.answers.length + 1) {
          refusal = const TableIssue(
            'Die Frage hat mehr als sieben akzeptierte Antworten.',
          );
        } else {
          cells[TableField.solution] = acceptedAnswers.first;
          answers(acceptedAnswers.skip(1));
          if (manualGrading) {
            losses.add(const TableIssue('Manuelle Bewertung'));
          }
          if (maxEdits != const ShortAnswerQuestion(id: '', prompt: '').maxEdits) {
            losses.add(const TableIssue('Fehlertoleranz'));
          }
        }
      case EstimationQuestion(
        :final correctValue,
        :final unit,
        :final minAccepted,
        :final maxAccepted,
      ):
        kind = TableKind.estimate;
        final values = [
          for (final value in [correctValue, minAccepted, maxAccepted])
            value == null ? '' : tableNumberText(value, german: german),
        ];
        if (correctValue == null) {
          refusal = _noSolution;
        } else if (values.contains(null) ||
            (minAccepted == null) != (maxAccepted == null)) {
          refusal = const TableIssue(
            'Die Zahlen der Frage lassen sich in der Tabelle nicht schreiben.',
          );
        } else {
          cells[TableField.solution] = values[0]!;
          answers([unit, values[1]!, values[2]!]);
          if (question.valueFormat != EstimationValueFormat.number) {
            losses.add(const TableIssue('Zeitformat (der Wert steht in Sekunden)'));
          }
          if (question.toleranceOnly) {
            losses.add(const TableIssue('Wertung „Nur Toleranz“'));
          }
          if (question.usesZeroScale &&
              question.zeroScale !=
                  const EstimationQuestion(id: '', prompt: '').zeroScale) {
            losses.add(const TableIssue('Skala für Zielwert 0'));
          }
        }
      case OrderingQuestion(:final items, :final correctOrder):
        kind = TableKind.ordering;
        if (correctOrder == null) {
          refusal = _noSolution;
        } else if (items.length > TableField.answers.length) {
          refusal = const TableIssue(
            'Die Frage hat mehr als sechs Elemente.',
          );
        } else {
          answers(items.map((item) => item.label));
          cells[TableField.solution] = _letters([
            for (final id in correctOrder)
              items.indexWhere((item) => item.id == id),
          ]);
        }
      case BuzzerQuestion() ||
          MatchingQuestion() ||
          LocationQuestion() ||
          ImagePinQuestion() ||
          CreativeQuestion():
        kind = null;
        refusal = TableIssue('Der Typ „{0}“ passt nicht in die Tabelle.', [
          question.kindLabel,
        ]);
    }
    if (refusal == null && title.isEmpty) {
      refusal = const TableIssue('Der Fragetext fehlt.');
    }

    final (points, scoringLosses) = switch (question.scoringRule) {
      FixedPointsRule(:final correctPoints, :final wrongPoints) => (
        correctPoints,
        [if (wrongPoints != 0) 'Punkte für falsche Antworten'],
      ),
      SpeedBonusRule(:final basePoints, :final wrongPoints) => (
        basePoints,
        ['Tempo-Bonus', if (wrongPoints != 0) 'Punkte für falsche Antworten'],
      ),
      FirstBuzzerRule(:final points) => (points, ['Buzzer-Wertung']),
    };
    if (refusal == null && (points < 0 || points > 1000000)) {
      refusal = const TableIssue(
        'Die Punktzahl liegt nicht zwischen 0 und 1000000.',
      );
    }
    if (refusal != null || kind == null) {
      skipped.add(TableExportNote(title, [?refusal]));
      continue;
    }
    losses.addAll(scoringLosses.map(TableIssue.new));
    if (question.media.isNotEmpty || question.solutionMedia.isNotEmpty) {
      losses.add(const TableIssue('Medien'));
    }
    if (question.hints.isNotEmpty) losses.add(const TableIssue('Tipps'));
    if (question.pictureReveal != null) {
      losses.add(const TableIssue('Schrittweises Aufdecken'));
    }
    if (question.softTimeLimit) {
      losses.add(const TableIssue('Weiches Zeitlimit'));
    }
    if (question.timeLimit.inMilliseconds % 1000 != 0) {
      losses.add(const TableIssue('Zeitlimit (auf ganze Sekunden gekürzt)'));
    }
    if (_formatted(question.prompt)) {
      losses.add(const TableIssue('Formatierung des Fragetexts'));
    }
    final note = markdownToPlain(question.adminNotes).trim();
    if (_formatted(question.adminNotes)) {
      losses.add(const TableIssue('Formatierung der Admin-Notiz'));
    }
    if (tags.any((tag) => tag.contains(RegExp('[,;\n]')))) {
      losses.add(const TableIssue('Tags mit Komma oder Semikolon'));
    }
    cells[TableField.type] = kind.written(german: german);
    cells[TableField.question] = title;
    cells[TableField.timeLimit] = '${question.timeLimit.inSeconds}';
    cells[TableField.points] = '$points';
    cells[TableField.category] = question.category?.trim() ?? '';
    cells[TableField.tags] = tags.join(', ');
    cells[TableField.difficulty] = switch (difficulty) {
      null => '',
      PoolDifficulty.easy => german ? 'einfach' : 'easy',
      PoolDifficulty.medium => german ? 'mittel' : 'medium',
      PoolDifficulty.hard => german ? 'schwer' : 'hard',
    };
    cells[TableField.adminNote] = note;
    rows.add(_row(cells));
    if (losses.isNotEmpty) reduced.add(TableExportNote(title, losses));
  }
  return TableExport(rows: rows, skipped: skipped, reduced: reduced);
}
