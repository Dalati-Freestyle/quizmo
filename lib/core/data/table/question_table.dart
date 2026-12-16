/// Questions from a table (#105): which column means what, and what every
/// row becomes. A row either becomes a question that passes the same
/// validation as every other question, or it is reported with what is wrong;
/// nothing is guessed (never a solution) and nothing is dropped silently.
///
/// The format is documented in `docs/table-import.md`.
library;

import 'package:equatable/equatable.dart';

import '../../engine/scoring_rules.dart';
import '../../models/markdown_text.dart';
import '../../models/question.dart';
import '../../models/question_pool.dart';
import '../../models/quiz.dart';
import '../../models/quiz_format.dart';
import 'csv_table.dart';
import 'table_data.dart';

/// Version of the table format (columns and their meaning); part of the
/// template's file name.
const kQuestionTableVersion = 1;

/// What a column of the table can be.
enum TableField {
  type('Typ', 'Type'),
  question('Frage', 'Question'),
  answerA('Antwort A', 'Answer A'),
  answerB('Antwort B', 'Answer B'),
  answerC('Antwort C', 'Answer C'),
  answerD('Antwort D', 'Answer D'),
  answerE('Antwort E', 'Answer E'),
  answerF('Antwort F', 'Answer F'),
  solution('Lösung', 'Solution'),
  timeLimit('Zeitlimit (Sekunden)', 'Time limit (seconds)'),
  points('Punkte', 'Points'),
  category('Kategorie', 'Category'),
  tags('Tags', 'Tags'),
  difficulty('Schwierigkeit', 'Difficulty'),
  adminNote('Admin-Notiz', 'Admin note');

  const TableField(this.german, this.english);

  /// Header of the German template; also the message key of the field.
  final String german;

  /// Header of the English template.
  final String english;

  String header({required bool german}) => german ? this.german : english;

  /// The six answer columns, A first.
  static const answers = [answerA, answerB, answerC, answerD, answerE, answerF];
}

/// The question kinds a table can hold.
enum TableKind {
  multipleChoice('Multiple Choice', 'Multiple choice'),
  multipleSelect('Mehrfachauswahl', 'Multiple select'),
  trueFalse('Wahr/Falsch', 'True/False'),
  shortAnswer('Kurzantwort', 'Short answer'),
  estimate('Schätzfrage', 'Estimate'),
  ordering('Sortieren', 'Ordering');

  const TableKind(this.german, this.english);

  /// Name in a German table; also the message key of the kind.
  final String german;

  /// Name in an English table.
  final String english;

  String written({required bool german}) => german ? this.german : english;
}

/// Lower case letters and digits only, umlauts written out: how headers and
/// type names are compared.
String _normalized(String text) => text
    .toLowerCase()
    .replaceAll('ä', 'ae')
    .replaceAll('ö', 'oe')
    .replaceAll('ü', 'ue')
    .replaceAll('ß', 'ss')
    .replaceAll(RegExp('[^a-z0-9]'), '');

const _kindNames = <TableKind, Set<String>>{
  TableKind.multipleChoice: {
    'multiplechoice',
    'mc',
    'singlechoice',
    'einfachauswahl',
    'auswahl',
    'auswahlfrage',
  },
  TableKind.multipleSelect: {
    'mehrfachauswahl',
    'multipleselect',
    'multipleselection',
    'multiselect',
    'mehrfachantwort',
    'multipleanswers',
  },
  TableKind.trueFalse: {
    'wahrfalsch',
    'truefalse',
    'wahroderfalsch',
    'trueorfalse',
    'richtigfalsch',
    'richtigoderfalsch',
    'wf',
    'tf',
  },
  TableKind.shortAnswer: {
    'kurzantwort',
    'freitext',
    'shortanswer',
    'freetext',
    'text',
    'textantwort',
  },
  TableKind.estimate: {
    'schaetzfrage',
    'schaetzen',
    'schaetzung',
    'estimate',
    'estimation',
  },
  TableKind.ordering: {
    'sortieren',
    'reihenfolge',
    'ordering',
    'order',
    'sort',
    'sorting',
    'sortierfrage',
  },
};

/// Kinds Quizmo has but a table cannot describe: named for the message.
const _unsupportedKinds = <String, Set<String>>{
  'Buzzer': {'buzzer', 'fastbuzzer', 'buzzerfrage'},
  'Zuordnung': {'zuordnung', 'zuordnen', 'matching', 'match'},
  'Ort auf der Karte': {
    'ortaufderkarte',
    'ort',
    'location',
    'karte',
    'kartenfrage',
    'map',
  },
  'Stelle auf Bild': {'stelleaufbild', 'imagepin', 'bildfrage', 'pin'},
  'Kreativaufgabe': {
    'kreativaufgabe',
    'kreativ',
    'creative',
    'zeichnen',
    'drawing',
    'foto',
    'photo',
  },
};

const _fieldNames = <TableField, Set<String>>{
  TableField.type: {
    'typ',
    'type',
    'fragetyp',
    'fragentyp',
    'frageart',
    'fragenart',
    'art',
    'kind',
    'questiontype',
  },
  TableField.question: {
    'frage',
    'question',
    'fragetext',
    'fragestellung',
    'aufgabe',
    'prompt',
    'questiontext',
  },
  TableField.solution: {
    'loesung',
    'loesungen',
    'solution',
    'richtigeantwort',
    'korrekteantwort',
    'correctanswer',
    'correct',
    'richtig',
    'antwort',
    'answer',
  },
  TableField.timeLimit: {
    'zeitlimit',
    'zeitlimitsekunden',
    'zeitlimits',
    'zeitlimitinsekunden',
    'timelimit',
    'timelimitseconds',
    'timelimits',
    'timelimitinseconds',
    'zeit',
    'time',
    'sekunden',
    'seconds',
    'dauer',
  },
  TableField.points: {'punkte', 'points', 'punktzahl', 'score', 'pts'},
  TableField.category: {'kategorie', 'category', 'thema', 'topic', 'rubrik'},
  TableField.tags: {
    'tags',
    'tag',
    'schlagworte',
    'schlagwoerter',
    'stichworte',
    'stichwoerter',
    'keywords',
    'labels',
  },
  TableField.difficulty: {
    'schwierigkeit',
    'schwierigkeitsgrad',
    'difficulty',
    'level',
    'niveau',
  },
  TableField.adminNote: {
    'adminnotiz',
    'adminnotizen',
    'notiz',
    'notizen',
    'adminnote',
    'adminnotes',
    'note',
    'notes',
    'anmerkung',
    'anmerkungen',
    'kommentar',
    'comment',
  },
};

/// The field a header names, in German or English; `null` when unknown.
TableField? fieldOfHeader(String header) {
  final name = _normalized(header);
  if (name.isEmpty) return null;
  for (final MapEntry(key: field, value: names) in _fieldNames.entries) {
    if (names.contains(name)) return field;
  }
  for (final (index, field) in TableField.answers.indexed) {
    final letter = String.fromCharCode(0x61 + index);
    final number = '${index + 1}';
    for (final word in const ['antwort', 'answer', 'option', 'auswahl', '']) {
      if (name == '$word$letter' ||
          (word.isNotEmpty && name == '$word$number')) {
        return field;
      }
    }
  }
  return null;
}

/// Which column holds which field.
final class TableMapping extends Equatable {
  const TableMapping({
    this.columns = const {},
    this.hasHeader = true,
    this.fixedKind,
  });

  /// Field → zero based column. A column belongs to one field at most.
  final Map<TableField, int> columns;

  /// Whether the first row names the columns (and is not a question).
  final bool hasHeader;

  /// The kind of every row when no column holds the type.
  final TableKind? fixedKind;

  /// What stops the whole import: the columns no row can do without.
  List<TableIssue> get problems => [
    if (!columns.containsKey(TableField.question))
      const TableIssue(
        'Der Spalte „{0}“ ist keine Spalte der Datei zugeordnet.',
        [TableField.question],
      ),
    if (!columns.containsKey(TableField.type) && fixedKind == null)
      const TableIssue(
        'Der Spalte „{0}“ ist keine Spalte der Datei zugeordnet. Ordne sie zu oder wähle einen Typ für alle Zeilen.',
        [TableField.type],
      ),
  ];

  /// The mapping with [field] in [column] (`null`: not in the file). A
  /// column another field used is taken away from that field.
  TableMapping assign(TableField field, int? column) => TableMapping(
    columns: {
      for (final MapEntry(:key, :value) in columns.entries)
        if (key != field && value != column) key: value,
      field: ?column,
    },
    hasHeader: hasHeader,
    fixedKind: fixedKind,
  );

  TableMapping copyWith({bool? hasHeader, Object? fixedKind = _unset}) =>
      TableMapping(
        columns: columns,
        hasHeader: hasHeader ?? this.hasHeader,
        fixedKind: identical(fixedKind, _unset)
            ? this.fixedKind
            : fixedKind as TableKind?,
      );

  @override
  List<Object?> get props => [columns, hasHeader, fixedKind];
}

const _unset = Object();

/// The mapping the headers of [sheet] suggest: every header that names a
/// field in German or English, the first column winning.
TableMapping detectMapping(TableSheet sheet) {
  final columns = <TableField, int>{};
  if (sheet.rows.isNotEmpty) {
    final header = sheet.rows.first;
    for (final (index, cell) in header.cells.indexed) {
      if (cell case TextCell(:final text)) {
        final field = fieldOfHeader(restoreCell(text.trim()));
        if (field != null) columns.putIfAbsent(field, () => index);
      }
    }
  }
  return TableMapping(columns: columns);
}

/// Something to tell about a row or the mapping: a German message key with
/// `{n}` placeholders. A [TableField] or [TableKind] among the [arguments]
/// stands for its (translated) name.
final class TableIssue extends Equatable {
  const TableIssue(this.message, [this.arguments = const []]);
  final String message;
  final List<Object?> arguments;

  @override
  List<Object?> get props => [message, arguments];
}

/// Why a valid row is not new.
enum TableDuplicate {
  /// The same question is already where the import goes.
  existing,

  /// The same question stands in an earlier row of the file.
  earlierRow,
}

/// What became of one row.
final class TableImportRow extends Equatable {
  const TableImportRow({
    required this.number,
    required this.title,
    this.kind,
    this.question,
    this.tags = const [],
    this.difficulty,
    this.errors = const [],
    this.notes = const [],
    this.duplicate,
    this.duplicateOfRow,
  });

  /// Row number in the file.
  final int number;

  /// The question text as it stands in the file, for the preview.
  final String title;
  final TableKind? kind;

  /// The question, when the row is valid. Its id is a placeholder.
  final Question? question;
  final List<String> tags;
  final PoolDifficulty? difficulty;

  /// Why the row cannot be taken over.
  final List<TableIssue> errors;

  /// What the reader should know about a valid row.
  final List<TableIssue> notes;
  final TableDuplicate? duplicate;

  /// With [TableDuplicate.earlierRow]: the row that holds it first.
  final int? duplicateOfRow;

  bool get isValid => question != null && errors.isEmpty;

  @override
  List<Object?> get props => [
    number,
    title,
    kind,
    question,
    tags,
    difficulty,
    errors,
    notes,
    duplicate,
    duplicateOfRow,
  ];
}

/// The checked table: every data row with its result.
final class TableImport {
  const TableImport(this.rows);
  final List<TableImportRow> rows;

  int get errorCount => rows.where((row) => !row.isValid).length;
  int get duplicateCount =>
      rows.where((row) => row.isValid && row.duplicate != null).length;
  int get newCount =>
      rows.where((row) => row.isValid && row.duplicate == null).length;

  /// The rows an import takes over.
  List<TableImportRow> chosen({required bool includeDuplicates}) => [
    for (final row in rows)
      if (row.isValid && (includeDuplicates || row.duplicate == null)) row,
  ];
}

/// The default time limit and points of the model: what an empty cell means.
final Duration kTableDefaultTimeLimit = const TrueFalseQuestion(
  id: '',
  prompt: '',
).timeLimit;
final int kTableDefaultPoints = const FixedPointsRule().correctPoints;

const _maxSeconds = 86400;
const _maxPoints = 1000000;

/// A number as people write it: `1500`, `1,5`, `1.5`, `1.234,56`,
/// `1,234.56`, `1 500`. `1.500` and `1,500` can be read both ways
/// ([ambiguous]); they are never decided here.
({double? value, bool ambiguous}) parseTableNumber(String input) {
  const none = (value: null, ambiguous: false);
  var text = input.trim();
  var negative = false;
  if (text.startsWith('-') || text.startsWith('−')) {
    negative = true;
    text = text.substring(1).trimLeft();
  } else if (text.startsWith('+')) {
    text = text.substring(1).trimLeft();
  }
  if (text.isEmpty) return none;
  final String digits;
  if (_spacedNumber.firstMatch(text) case final match?) {
    final whole = match[1]!.replaceAll(RegExp(r'\D'), '');
    digits = match[2] == null ? whole : '$whole.${match[2]}';
  } else if (_wholeNumber.hasMatch(text)) {
    digits = text;
  } else if (!_numberCharacters.hasMatch(text)) {
    return none;
  } else {
    final dots = '.'.allMatches(text).length;
    final commas = ','.allMatches(text).length;
    if (dots > 0 && commas > 0) {
      final decimal = text.lastIndexOf('.') > text.lastIndexOf(',') ? '.' : ',';
      final group = decimal == '.' ? ',' : '.';
      final index = text.lastIndexOf(decimal);
      final whole = text.substring(0, index);
      final fraction = text.substring(index + 1);
      if (!_grouped(whole, group) || !_wholeNumber.hasMatch(fraction)) {
        return none;
      }
      digits = '${whole.replaceAll(group, '')}.$fraction';
    } else {
      final separator = dots > 0 ? '.' : ',';
      if (dots + commas > 1) {
        if (!_grouped(text, separator)) return none;
        digits = text.replaceAll(separator, '');
      } else {
        final index = text.indexOf(separator);
        final whole = text.substring(0, index);
        final fraction = text.substring(index + 1);
        if (!_wholeNumber.hasMatch(fraction) ||
            (whole.isNotEmpty && !_wholeNumber.hasMatch(whole))) {
          return none;
        }
        if (fraction.length == 3 && _groupStart.hasMatch(whole)) {
          return (value: null, ambiguous: true);
        }
        digits = '${whole.isEmpty ? '0' : whole}.$fraction';
      }
    }
  }
  final value = double.tryParse(digits);
  if (value == null || !value.isFinite) return none;
  return (value: negative ? -value : value, ambiguous: false);
}

final _spacedNumber = RegExp("^(\\d{1,3}(?:[    '’]\\d{3})+)(?:[.,](\\d+))?\$");
final _wholeNumber = RegExp(r'^\d+$');
final _numberCharacters = RegExp(r'^[\d.,]+$');
final _groupStart = RegExp(r'^[1-9]\d{0,2}$');

bool _grouped(String text, String separator) =>
    RegExp('^\\d{1,3}(?:${RegExp.escape(separator)}\\d{3})+\$').hasMatch(text);

/// [value] as text that [parseTableNumber] reads back exactly: no thousands
/// separators, a comma for [german]. `null` when only an exponent could
/// write it.
String? tableNumberText(double value, {required bool german}) {
  if (!value.isFinite) return null;
  var text = value.toString();
  if (text.contains('e')) {
    text = value.toStringAsFixed(20);
    if (text.contains('.')) {
      text = text
          .replaceFirst(RegExp(r'0+$'), '')
          .replaceFirst(RegExp(r'\.$'), '');
    }
    if (double.tryParse(text) != value) return null;
  }
  if (text.endsWith('.0')) text = text.substring(0, text.length - 2);
  // `1.234` could be read as 1234: one more digit makes it a decimal.
  if (RegExp(r'^-?[1-9]\d{0,2}\.\d{3}$').hasMatch(text)) text = '${text}0';
  return german ? text.replaceAll('.', ',') : text;
}

const _trueWords = {'wahr', 'true', 'richtig', 'ja', 'yes', 'stimmt'};
const _falseWords = {'falsch', 'false', 'nein', 'no', 'stimmtnicht'};

const _difficultyWords = <PoolDifficulty, Set<String>>{
  PoolDifficulty.easy: {'einfach', 'leicht', 'easy'},
  PoolDifficulty.medium: {'mittel', 'medium', 'mittelschwer'},
  PoolDifficulty.hard: {'schwer', 'schwierig', 'hard', 'difficult'},
};

final _letterSeparators = RegExp(r'[\s,;/|>+&→]');
final _letters = RegExp(r'^[A-F]+$');

/// The answer columns (0 = A) a cell such as `C, A, B` names; `null` when
/// the cell is anything but letters from A to F.
List<int>? _letterIndexes(String text) {
  final compact = text.toUpperCase().replaceAll(_letterSeparators, '');
  if (!_letters.hasMatch(compact)) return null;
  return [for (final unit in compact.codeUnits) unit - 0x41];
}

String _letter(int index) => String.fromCharCode(0x41 + index);

String _short(String text) {
  final line = text.replaceAll(RegExp(r'\s+'), ' ');
  return line.length > 60 ? '${line.substring(0, 57)}…' : line;
}

/// Reads the cells of one row and collects what is wrong with them.
final class _Reader {
  _Reader(this.row, this.mapping, {required this.german});

  final TableRow row;
  final TableMapping mapping;
  final bool german;
  final errors = <TableIssue>[];
  final notes = <TableIssue>[];
  final _texts = <TableField, String>{};

  TableCell cell(TableField field) => switch (mapping.columns[field]) {
    final column? => row[column],
    null => TextCell.empty,
  };

  bool has(TableField field) => !cell(field).isEmpty;

  /// The cell as text, trimmed; empty when there is none. A number of an
  /// Excel sheet is written the way the sheet shows it.
  String text(TableField field) => _texts.putIfAbsent(
    field,
    () => switch (cell(field)) {
      TextCell(:final text) => restoreCell(
        text.trim(),
      ).replaceAll('\r\n', '\n').trim(),
      NumberCell(:final value) =>
        tableNumberText(value, german: german) ?? '$value',
      BoolCell(:final value) =>
        german ? (value ? 'WAHR' : 'FALSCH') : (value ? 'TRUE' : 'FALSE'),
      UnreadableCell(:final problem, :final raw) => _unreadable(
        field,
        problem,
        raw,
      ),
    },
  );

  String _unreadable(TableField field, CellProblem problem, String raw) {
    errors.add(switch (problem) {
      CellProblem.date => TableIssue(
        'Spalte „{0}“: Die Zelle ist als Datum oder Uhrzeit formatiert. Bitte in Excel als Text oder Zahl formatieren und den Wert neu eingeben.',
        [field],
      ),
      CellProblem.formulaError => TableIssue(
        'Spalte „{0}“: Die Zelle enthält einen Formelfehler ({1}).',
        [field, raw],
      ),
    });
    return '';
  }

  /// A number; `null` when the cell is empty or (reported) no number.
  double? number(TableField field) {
    final value = cell(field);
    if (value is NumberCell) return value.value;
    final written = text(field);
    if (written.isEmpty) return null;
    final parsed = parseTableNumber(written);
    if (parsed.ambiguous) {
      errors.add(
        TableIssue(
          'Spalte „{0}“: Die Zahl „{1}“ ist mehrdeutig (Tausenderpunkt oder Dezimalzeichen?). Bitte ohne Tausendertrennzeichen schreiben, zum Beispiel 1500 oder 1,5.',
          [field, written],
        ),
      );
    } else if (parsed.value == null) {
      errors.add(
        TableIssue('Spalte „{0}“: „{1}“ ist keine Zahl.', [field, written]),
      );
    }
    return parsed.value;
  }

  /// A whole number from 0 to [max]; `null` when the cell is empty or
  /// (reported with [message]) something else.
  int? whole(TableField field, int max, String message) {
    final value = cell(field);
    final written = text(field);
    if (written.isEmpty) return null;
    final int? parsed;
    if (value is NumberCell) {
      parsed = value.value == value.value.roundToDouble() && value.value >= 0
          ? value.value.toInt()
          : null;
    } else {
      parsed = RegExp(r'^\d{1,9}$').hasMatch(written)
          ? int.parse(written)
          : null;
    }
    if (parsed == null || parsed > max) {
      errors.add(TableIssue(message, [field, written, max]));
      return null;
    }
    return parsed;
  }

  /// Reports every filled cell of [fields]: [kind] has no use for them, and
  /// leaving them out without a word would drop content.
  void unused(Iterable<TableField> fields, TableKind kind) {
    for (final field in fields) {
      if (!has(field)) continue;
      errors.add(
        TableIssue(
          'Die Spalte „{0}“ wird beim Typ „{1}“ nicht verwendet, enthält aber „{2}“.',
          [field, kind, _short(text(field))],
        ),
      );
    }
  }

  /// The filled answer columns: (0 = A, text).
  List<(int, String)> answers() => [
    for (final (index, field) in TableField.answers.indexed)
      if (text(field) case final value when value.isNotEmpty) (index, value),
  ];
}

/// Checks every data row of [sheet] with [mapping].
///
/// [german] decides how numbers and truth values of an Excel sheet are
/// written when they land in a text. [existing] holds the content signatures
/// (`QuestionPool.contentSignature`) of the questions already at the
/// destination. With [snowflake] the questions go into a Biggest Snowflake
/// quiz (only comparable kinds, no solutions); with [poolMetadata] `false`
/// they go into a quiz, which has no tags and no difficulty.
TableImport convertTable(
  TableSheet sheet,
  TableMapping mapping, {
  required bool german,
  Set<String> existing = const {},
  bool snowflake = false,
  bool poolMetadata = true,
}) {
  if (mapping.problems.isNotEmpty) return const TableImport([]);
  final rows = mapping.hasHeader ? sheet.rows.skip(1) : sheet.rows;
  var headerWidth = 0;
  if (mapping.hasHeader && sheet.rows.isNotEmpty) {
    final header = sheet.rows.first.cells;
    headerWidth = header.length;
    while (headerWidth > 0 && header[headerWidth - 1].isEmpty) {
      headerWidth--;
    }
  }
  final seen = <String, int>{};
  final result = <TableImportRow>[];
  for (final row in rows) {
    var converted = _convert(
      row,
      mapping,
      german: german,
      headerWidth: headerWidth,
      snowflake: snowflake,
      poolMetadata: poolMetadata,
    );
    if (converted.isValid) {
      final signature = QuestionPool.contentSignature(converted.question!);
      if (existing.contains(signature)) {
        converted = _duplicate(converted, TableDuplicate.existing, null);
      } else if (seen[signature] case final first?) {
        converted = _duplicate(converted, TableDuplicate.earlierRow, first);
      } else {
        seen[signature] = row.number;
      }
    }
    result.add(converted);
  }
  return TableImport(result);
}

TableImportRow _duplicate(
  TableImportRow row,
  TableDuplicate duplicate,
  int? ofRow,
) => TableImportRow(
  number: row.number,
  title: row.title,
  kind: row.kind,
  question: row.question,
  tags: row.tags,
  difficulty: row.difficulty,
  errors: row.errors,
  notes: row.notes,
  duplicate: duplicate,
  duplicateOfRow: ofRow,
);

TableImportRow _convert(
  TableRow row,
  TableMapping mapping, {
  required bool german,
  required int headerWidth,
  required bool snowflake,
  required bool poolMetadata,
}) {
  final reader = _Reader(row, mapping, german: german);
  final errors = reader.errors;
  if (row.problem case final problem?) {
    return TableImportRow(
      number: row.number,
      title: '',
      errors: [
        switch (problem) {
          RowProblem.unterminatedQuote => const TableIssue(
            'Ein Anführungszeichen wird nicht geschlossen: Die Zeile reicht bis zum Ende der Datei. Bitte die Anführungszeichen in dieser Zeile prüfen.',
          ),
          RowProblem.textAfterQuote => const TableIssue(
            'Nach einem schließenden Anführungszeichen steht weiterer Text. Anführungszeichen im Text müssen verdoppelt werden ("").',
          ),
        },
      ],
    );
  }
  if (headerWidth > 0) {
    final filled = [
      for (var i = headerWidth; i < row.cells.length; i++)
        if (!row.cells[i].isEmpty) i,
    ];
    if (filled.isNotEmpty) {
      errors.add(
        TableIssue(
          'Die Zeile hat Inhalt in Spalte {0}, die Kopfzeile aber nur {1} Spalten. Enthält ein Text das Trennzeichen, muss er in Anführungszeichen stehen.',
          [columnLetters(filled.first), headerWidth],
        ),
      );
    }
  }

  final prompt = reader.text(TableField.question);
  if (prompt.isEmpty) errors.add(const TableIssue('Der Fragetext fehlt.'));

  TableKind? kind = mapping.fixedKind;
  if (mapping.columns.containsKey(TableField.type)) {
    kind = null;
    final written = reader.text(TableField.type);
    final name = _normalized(written);
    if (written.isEmpty) {
      if (!errors.any((e) => e.arguments.contains(TableField.type))) {
        errors.add(const TableIssue('Der Typ fehlt.'));
      }
    } else {
      for (final MapEntry(key: candidate, value: names) in _kindNames.entries) {
        if (names.contains(name)) kind = candidate;
      }
      if (kind == null) {
        final unsupported = _unsupportedKinds.entries
            .where((entry) => entry.value.contains(name))
            .firstOrNull
            ?.key;
        errors.add(
          unsupported == null
              ? TableIssue(
                  'Unbekannter Typ „{0}“. Möglich sind: Multiple Choice, Mehrfachauswahl, Wahr/Falsch, Kurzantwort, Schätzfrage, Sortieren.',
                  [_short(written)],
                )
              : TableIssue(
                  'Der Typ „{0}“ lässt sich noch nicht aus einer Tabelle importieren. Möglich sind: Multiple Choice, Mehrfachauswahl, Wahr/Falsch, Kurzantwort, Schätzfrage, Sortieren.',
                  [_short(written)],
                ),
        );
      }
    }
  }

  final seconds = reader.whole(
    TableField.timeLimit,
    _maxSeconds,
    'Spalte „{0}“: „{1}“ ist keine ganze Zahl von Sekunden (0 = ohne Zeitlimit, höchstens {2}).',
  );
  final points = reader.whole(
    TableField.points,
    _maxPoints,
    'Spalte „{0}“: „{1}“ ist keine ganze Punktzahl von 0 bis {2}.',
  );
  final category = reader.text(TableField.category);
  final note = reader.text(TableField.adminNote);

  final tags = <String>[];
  for (final part in reader.text(TableField.tags).split(RegExp('[,;\n]'))) {
    final tag = part.trim();
    if (tag.isNotEmpty &&
        !tags.any((own) => own.toLowerCase() == tag.toLowerCase())) {
      tags.add(tag);
    }
  }

  PoolDifficulty? difficulty;
  final difficultyText = reader.text(TableField.difficulty);
  if (difficultyText.isNotEmpty) {
    final name = _normalized(difficultyText);
    for (final MapEntry(key: candidate, value: words)
        in _difficultyWords.entries) {
      if (words.contains(name)) difficulty = candidate;
    }
    if (difficulty == null) {
      errors.add(
        TableIssue(
          'Spalte „{0}“: „{1}“ ist keine bekannte Schwierigkeit (möglich: einfach, mittel, schwer).',
          [TableField.difficulty, _short(difficultyText)],
        ),
      );
    }
  }

  Question? question;
  if (kind != null) {
    final draft = _QuestionDraft(
      id: 'table-row-${row.number}',
      prompt: escapeMarkdown(prompt),
      timeLimit: seconds == null
          ? kTableDefaultTimeLimit
          : Duration(seconds: seconds),
      scoringRule: FixedPointsRule(
        correctPoints: points ?? kTableDefaultPoints,
      ),
      category: category.isEmpty ? null : category,
      adminNotes: escapeMarkdown(note),
    );
    // One builder per kind of the table; the result is an ordinary question.
    question = switch (kind) {
      TableKind.multipleChoice => _choice(reader, draft, kind),
      TableKind.multipleSelect => _choice(reader, draft, kind),
      TableKind.trueFalse => _trueFalse(reader, draft),
      TableKind.shortAnswer => _shortAnswer(reader, draft),
      TableKind.estimate => _estimate(reader, draft),
      TableKind.ordering => _ordering(reader, draft),
    };
  }

  if (question != null && errors.isEmpty && snowflake) {
    if (!question.supportsUniqueness) {
      errors.add(
        TableIssue(
          'Der Typ „{0}“ ist in Biggest Snowflake nicht spielbar (nur Multiple Choice, Mehrfachauswahl, Wahr/Falsch und Sortieren).',
          [kind],
        ),
      );
    } else {
      question = question.withoutSolution();
      reader.notes.add(
        const TableIssue(
          'Die Lösung wird nicht übernommen: Biggest Snowflake speichert keine Lösungen.',
        ),
      );
    }
  }
  if (question != null && errors.isEmpty) {
    // The same validation as for every other question of a quiz.
    final now = DateTime.utc(2026);
    for (final message in Quiz(
      id: 'table',
      name: 'Table',
      description: 'Table',
      category: 'Table',
      createdAt: now,
      updatedAt: now,
      format: snowflake ? const SnowflakeFormat() : const StandardFormat(),
      questions: [question],
    ).validationErrors()) {
      errors.add(TableIssue(message));
    }
  }
  if (!poolMetadata && (tags.isNotEmpty || difficulty != null)) {
    reader.notes.add(
      const TableIssue(
        'Tags und Schwierigkeit gibt es nur im Fragenpool; in ein Quiz werden sie nicht übernommen.',
      ),
    );
  }
  return TableImportRow(
    number: row.number,
    title: prompt,
    kind: kind,
    question: errors.isEmpty ? question : null,
    tags: poolMetadata ? tags : const [],
    difficulty: poolMetadata ? difficulty : null,
    errors: List.unmodifiable(errors),
    notes: List.unmodifiable(reader.notes),
  );
}

/// What every kind shares.
final class _QuestionDraft {
  const _QuestionDraft({
    required this.id,
    required this.prompt,
    required this.timeLimit,
    required this.scoringRule,
    required this.category,
    required this.adminNotes,
  });
  final String id;
  final String prompt;
  final Duration timeLimit;
  final ScoringRule scoringRule;
  final String? category;
  final String adminNotes;
}

String _optionId(int index) => String.fromCharCode(0x61 + index);

Question? _choice(_Reader reader, _QuestionDraft draft, TableKind kind) {
  final answers = reader.answers();
  if (answers.length < 2) {
    reader.errors.add(
      const TableIssue('Mindestens zwei Antworten angeben (Antwort A bis F).'),
    );
  }
  final solution = reader.text(TableField.solution);
  List<int>? correct;
  if (solution.isEmpty) {
    if (!reader.errors.any((e) => e.arguments.contains(TableField.solution))) {
      reader.errors.add(const TableIssue('Die Lösung fehlt.'));
    }
  } else {
    correct = _choiceSolution(reader, solution, answers);
  }
  if (correct == null || answers.length < 2) return null;
  final multiple = kind == TableKind.multipleSelect || correct.length > 1;
  return MultipleChoiceQuestion(
    id: draft.id,
    prompt: draft.prompt,
    options: [
      for (final (index, text) in answers)
        AnswerOption(id: _optionId(index), label: text),
    ],
    correctOptionId: multiple ? null : _optionId(correct.single),
    correctOptionIds: multiple ? [for (final i in correct) _optionId(i)] : null,
    allowMultipleAnswers: multiple,
    scoringRule: draft.scoringRule,
    timeLimit: draft.timeLimit,
    category: draft.category,
    adminNotes: draft.adminNotes,
  );
}

/// The answer columns [solution] names: letters, or the exact text of one
/// answer. A cell that can be read both ways with different results is an
/// error, never a choice.
List<int>? _choiceSolution(
  _Reader reader,
  String solution,
  List<(int, String)> answers,
) {
  final letters = _letterIndexes(solution);
  final byText = [
    for (final (index, text) in answers)
      if (text.toLowerCase() == solution.toLowerCase()) index,
  ];
  if (byText.length > 1) {
    reader.errors.add(
      TableIssue(
        'Die Lösung „{0}“ steht als Text in mehreren Antworten ({1}). Bitte den Buchstaben der richtigen Antwort angeben.',
        [_short(solution), byText.map(_letter).join(', ')],
      ),
    );
    return null;
  }
  if (letters != null && byText.isNotEmpty) {
    if (letters.length == 1 && letters.single == byText.single) return letters;
    reader.errors.add(
      TableIssue(
        'Die Lösung „{0}“ ist mehrdeutig: als Buchstabe meint sie Antwort {1}, als Text Antwort {2}.',
        [
          _short(solution),
          letters.map(_letter).join(', '),
          _letter(byText.single),
        ],
      ),
    );
    return null;
  }
  if (byText.isNotEmpty) return byText;
  if (letters == null) {
    reader.errors.add(
      TableIssue(
        'Die Lösung „{0}“ ist weder ein Buchstabe von A bis F noch der Text einer Antwort.',
        [_short(solution)],
      ),
    );
    return null;
  }
  if (letters.toSet().length != letters.length) {
    reader.errors.add(
      TableIssue('Die Lösung „{0}“ nennt eine Antwort mehrfach.', [
        _short(solution),
      ]),
    );
    return null;
  }
  final filled = {for (final (index, _) in answers) index};
  final missing = letters.where((index) => !filled.contains(index));
  if (missing.isNotEmpty) {
    reader.errors.add(
      TableIssue('Die Lösung nennt Antwort {0}, aber diese Spalte ist leer.', [
        missing.map(_letter).join(', '),
      ]),
    );
    return null;
  }
  return [...letters]..sort();
}

Question? _trueFalse(_Reader reader, _QuestionDraft draft) {
  reader.unused(TableField.answers, TableKind.trueFalse);
  bool? correct;
  final cell = reader.cell(TableField.solution);
  final written = reader.text(TableField.solution);
  if (cell is BoolCell) {
    correct = cell.value;
  } else if (written.isEmpty) {
    if (!reader.errors.any((e) => e.arguments.contains(TableField.solution))) {
      reader.errors.add(const TableIssue('Die Lösung fehlt.'));
    }
  } else {
    final word = _normalized(written);
    if (_trueWords.contains(word)) {
      correct = true;
    } else if (_falseWords.contains(word)) {
      correct = false;
    } else {
      reader.errors.add(
        TableIssue(
          'Die Lösung „{0}“ ist weder Wahr noch Falsch (möglich: wahr, falsch, richtig, ja, nein, true, false, yes, no).',
          [_short(written)],
        ),
      );
    }
  }
  if (correct == null) return null;
  return TrueFalseQuestion(
    id: draft.id,
    prompt: draft.prompt,
    correctAnswer: correct,
    scoringRule: draft.scoringRule,
    timeLimit: draft.timeLimit,
    category: draft.category,
    adminNotes: draft.adminNotes,
  );
}

Question? _shortAnswer(_Reader reader, _QuestionDraft draft) {
  final solution = reader.text(TableField.solution);
  if (solution.isEmpty) {
    if (!reader.errors.any((e) => e.arguments.contains(TableField.solution))) {
      reader.errors.add(const TableIssue('Die Lösung fehlt.'));
    }
    return null;
  }
  return ShortAnswerQuestion(
    id: draft.id,
    prompt: draft.prompt,
    // The answer columns hold further spellings that count as correct.
    acceptedAnswers: [solution, for (final (_, text) in reader.answers()) text],
    scoringRule: draft.scoringRule,
    timeLimit: draft.timeLimit,
    category: draft.category,
    adminNotes: draft.adminNotes,
  );
}

Question? _estimate(_Reader reader, _QuestionDraft draft) {
  reader.unused(TableField.answers.skip(3), TableKind.estimate);
  final hadSolution = reader.has(TableField.solution);
  final before = reader.errors.length;
  final target = reader.number(TableField.solution);
  if (!hadSolution && reader.errors.length == before) {
    reader.errors.add(const TableIssue('Die Lösung fehlt.'));
  }
  final unit = reader.text(TableField.answerA);
  final hasMin = reader.has(TableField.answerB);
  final hasMax = reader.has(TableField.answerC);
  final min = reader.number(TableField.answerB);
  final max = reader.number(TableField.answerC);
  if (hasMin != hasMax) {
    reader.errors.add(
      const TableIssue(
        'Für den gültigen Bereich einer Schätzfrage Antwort B (von) und Antwort C (bis) angeben, oder beide leer lassen.',
      ),
    );
  }
  if (target == null || reader.errors.length != before) return null;
  return EstimationQuestion(
    id: draft.id,
    prompt: draft.prompt,
    correctValue: target,
    unit: unit,
    minAccepted: min,
    maxAccepted: max,
    scoringRule: draft.scoringRule,
    timeLimit: draft.timeLimit,
    category: draft.category,
    adminNotes: draft.adminNotes,
  );
}

Question? _ordering(_Reader reader, _QuestionDraft draft) {
  final items = reader.answers();
  if (items.length < 2) {
    reader.errors.add(
      const TableIssue(
        'Mindestens zwei Elemente zum Sortieren angeben (Antwort A bis F).',
      ),
    );
  }
  final solution = reader.text(TableField.solution);
  if (solution.isEmpty) {
    if (!reader.errors.any((e) => e.arguments.contains(TableField.solution))) {
      reader.errors.add(const TableIssue('Die Lösung fehlt.'));
    }
    return null;
  }
  final order = _letterIndexes(solution);
  final filled = {for (final (index, _) in items) index};
  if (order == null ||
      order.length != filled.length ||
      order.toSet().length != order.length ||
      !order.every(filled.contains)) {
    reader.errors.add(
      TableIssue(
        'Die Lösung „{0}“ muss die richtige Reihenfolge als Buchstaben nennen und jede ausgefüllte Antwort genau einmal enthalten (zum Beispiel „C, A, B“).',
        [_short(solution)],
      ),
    );
    return null;
  }
  if (items.length < 2) return null;
  return OrderingQuestion(
    id: draft.id,
    prompt: draft.prompt,
    items: [
      for (final (index, text) in items)
        AnswerOption(id: _optionId(index), label: text),
    ],
    correctOrder: [for (final index in order) _optionId(index)],
    scoringRule: draft.scoringRule,
    timeLimit: draft.timeLimit,
    category: draft.category,
    adminNotes: draft.adminNotes,
  );
}
