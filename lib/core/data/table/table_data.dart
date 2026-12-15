/// A table read from a CSV or Excel file (#105): rows of typed cells, as a
/// spreadsheet shows them. Pure Dart; what the cells mean is decided by
/// `question_table.dart`.
library;

import 'package:equatable/equatable.dart';

/// One cell of a table.
sealed class TableCell extends Equatable {
  const TableCell();

  /// Whether the cell holds nothing (white space counts as nothing).
  bool get isEmpty => false;
}

/// Text, exactly as it stands in the file.
final class TextCell extends TableCell {
  const TextCell(this.text);

  /// The cell every missing position stands for.
  static const empty = TextCell('');

  final String text;

  @override
  bool get isEmpty => text.trim().isEmpty;

  @override
  List<Object?> get props => [text];
}

/// A number stored as a number (Excel); CSV files only hold text.
final class NumberCell extends TableCell {
  const NumberCell(this.value);
  final double value;

  @override
  List<Object?> get props => [value];
}

/// A truth value stored as such (Excel `WAHR` / `TRUE`).
final class BoolCell extends TableCell {
  const BoolCell(this.value);
  final bool value;

  @override
  List<Object?> get props => [value];
}

/// Why a cell cannot be used.
enum CellProblem {
  /// The cell is formatted as a date or time: its stored number is not what
  /// the sheet shows, and Excel often turns typed text such as `1.5` into one.
  date,

  /// The cell holds a formula error such as `#DIV/0!`.
  formulaError,
}

/// A cell whose value must not be taken over: using it would be a guess.
final class UnreadableCell extends TableCell {
  const UnreadableCell(this.problem, this.raw);
  final CellProblem problem;

  /// What the file stores, for the message.
  final String raw;

  @override
  List<Object?> get props => [problem, raw];
}

/// What is wrong with a whole row of a CSV file.
enum RowProblem {
  /// A quotation mark is never closed: the row swallowed the rest of the file.
  unterminatedQuote,

  /// Text follows a closing quotation mark (`"a"b`).
  textAfterQuote,
}

/// One row with its number in the file, as a spreadsheet counts (the header
/// is row 1; a quoted field with line breaks is still one row).
final class TableRow extends Equatable {
  const TableRow(this.number, this.cells, {this.problem});

  final int number;
  final List<TableCell> cells;
  final RowProblem? problem;

  bool get isEmpty => problem == null && cells.every((cell) => cell.isEmpty);

  /// The cell at [index]; empty beyond the end of the row.
  TableCell operator [](int index) =>
      index >= 0 && index < cells.length ? cells[index] : TextCell.empty;

  @override
  List<Object?> get props => [number, cells, problem];
}

/// How the text of a CSV file was encoded.
enum TableEncoding {
  utf8,
  utf8WithBom,
  utf16,

  /// The Windows code page of Western Europe ("ANSI"), which Excel writes
  /// for its plain "CSV" format. Detected, never certain.
  windows1252;

  /// Message key of the name.
  String get label => switch (this) {
    utf8 => 'UTF-8',
    utf8WithBom => 'UTF-8 mit BOM',
    utf16 => 'UTF-16',
    windows1252 => 'Windows-1252',
  };
}

/// Where a table came from.
enum TableSource { csv, xlsx }

/// A table: every row that holds something, in file order.
final class TableSheet extends Equatable {
  const TableSheet({
    required this.source,
    required this.rows,
    this.emptyRows = 0,
    this.encoding,
    this.delimiter,
    this.sheetName,
    this.sheetCount = 1,
  });

  /// Builds a sheet from all [rows]; rows without content are counted, not
  /// kept.
  factory TableSheet.of(
    TableSource source,
    List<TableRow> rows, {
    TableEncoding? encoding,
    String? delimiter,
    String? sheetName,
    int sheetCount = 1,
  }) {
    final kept = [
      for (final row in rows)
        if (!row.isEmpty) row,
    ];
    return TableSheet(
      source: source,
      rows: kept,
      emptyRows: rows.length - kept.length,
      encoding: encoding,
      delimiter: delimiter,
      sheetName: sheetName,
      sheetCount: sheetCount,
    );
  }

  final TableSource source;
  final List<TableRow> rows;

  /// Rows without any content that were left out.
  final int emptyRows;

  /// CSV only.
  final TableEncoding? encoding;

  /// CSV only: the separator the file was read with.
  final String? delimiter;

  /// Excel only: the sheet that was read (always the first one).
  final String? sheetName;

  /// Excel only: how many sheets the workbook has.
  final int sheetCount;

  /// The widest row.
  int get columnCount => rows.fold(
    0,
    (max, row) => row.cells.length > max ? row.cells.length : max,
  );

  @override
  List<Object?> get props => [
    source,
    rows,
    emptyRows,
    encoding,
    delimiter,
    sheetName,
    sheetCount,
  ];
}

/// A file that cannot be read as a table at all. [message] is a German
/// message key with `{n}` placeholders for [arguments].
final class TableFileException implements Exception {
  const TableFileException(this.message, [this.arguments = const []]);
  final String message;
  final List<Object?> arguments;

  @override
  String toString() => 'TableFileException: $message';
}

/// The letters of the zero based column [index]: `A`, `B`, … `Z`, `AA`.
String columnLetters(int index) {
  var value = index + 1;
  final letters = StringBuffer();
  while (value > 0) {
    final rest = (value - 1) % 26;
    letters.write(String.fromCharCode(65 + rest));
    value = (value - 1) ~/ 26;
  }
  return letters.toString().split('').reversed.join();
}
