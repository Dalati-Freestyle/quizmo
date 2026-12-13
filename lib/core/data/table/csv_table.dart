/// CSV files as tables (#105): encoding, separator, quoting, and writing
/// them back without letting a spreadsheet run a cell as a formula.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'table_data.dart';

/// The separators a file may use, in the order ties are decided.
const kCsvDelimiters = [';', ',', '\t', '|'];

/// The text of [bytes] and how it was encoded.
///
/// UTF-8 (with or without byte order mark) and UTF-16 are certain. Bytes that
/// are no valid UTF-8 are read as Windows-1252 only when everything in them
/// is plausible for that code page; otherwise the file is refused, so
/// umlauts never arrive as wrong characters.
({String text, TableEncoding encoding}) decodeTableText(Uint8List bytes) {
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    try {
      return (
        text: utf8.decode(Uint8List.sublistView(bytes, 3)),
        encoding: TableEncoding.utf8WithBom,
      );
    } on FormatException {
      throw const TableFileException(
        'Die Datei beginnt als UTF-8, enthält aber ungültige Zeichen. Bitte als „CSV UTF-8“ neu speichern.',
      );
    }
  }
  if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
    return (
      text: _utf16(bytes, 2, littleEndian: true),
      encoding: TableEncoding.utf16,
    );
  }
  if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
    return (
      text: _utf16(bytes, 2, littleEndian: false),
      encoding: TableEncoding.utf16,
    );
  }
  final zeros = bytes.where((byte) => byte == 0).length;
  if (zeros > 0) {
    // UTF-16 without a mark: every other byte of western text is zero.
    final even = [
      for (var i = 0; i < bytes.length; i += 2)
        if (bytes[i] == 0) i,
    ].length;
    final odd = zeros - even;
    if (bytes.length.isEven && zeros * 4 >= bytes.length) {
      if (even == 0) {
        return (
          text: _utf16(bytes, 0, littleEndian: true),
          encoding: TableEncoding.utf16,
        );
      }
      if (odd == 0) {
        return (
          text: _utf16(bytes, 0, littleEndian: false),
          encoding: TableEncoding.utf16,
        );
      }
    }
    throw const TableFileException(
      'Die Datei ist keine Texttabelle. Bitte eine CSV-Datei oder eine Excel-Arbeitsmappe (.xlsx) wählen.',
    );
  }
  try {
    return (text: utf8.decode(bytes), encoding: TableEncoding.utf8);
  } on FormatException {
    return (text: _windows1252(bytes), encoding: TableEncoding.windows1252);
  }
}

String _utf16(Uint8List bytes, int start, {required bool littleEndian}) {
  if ((bytes.length - start).isOdd) {
    throw const TableFileException(
      'Die Datei ist als UTF-16 gekennzeichnet, aber unvollständig. Bitte als „CSV UTF-8“ neu speichern.',
    );
  }
  final data = ByteData.sublistView(bytes, start);
  final units = Uint16List(data.lengthInBytes ~/ 2);
  for (var i = 0; i < units.length; i++) {
    units[i] = data.getUint16(i * 2, littleEndian ? Endian.little : Endian.big);
  }
  return String.fromCharCodes(units);
}

/// Windows-1252 for the bytes 0x80–0x9F; 0 where the code page has nothing.
const _cp1252High = [
  0x20AC, 0, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, //
  0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0, 0x017D, 0, //
  0, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, //
  0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0, 0x017E, 0x0178, //
];

/// Bytes of 0x80–0x9F that ordinary text of Western Europe uses: the euro
/// sign, quotation marks, dashes, the ellipsis, the bullet and ™. The others
/// (Š, ƒ, ‰, …) are what umlauts of other code pages (Mac, DOS) turn into.
const _plausibleHigh = {
  0x80, 0x82, 0x84, 0x85, 0x91, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x99, //
};

const _notWindows1252 = TableFileException(
  'Der Zeichensatz der Datei ist nicht sicher erkennbar (weder UTF-8 noch eindeutig Windows-1252). Bitte in Excel als „CSV UTF-8 (durch Trennzeichen getrennt)“ oder als .xlsx speichern.',
);

String _windows1252(Uint8List bytes) {
  final units = Uint16List(bytes.length);
  for (var i = 0; i < bytes.length; i++) {
    final byte = bytes[i];
    if (byte < 0x20 && byte != 0x09 && byte != 0x0A && byte != 0x0D) {
      throw const TableFileException(
        'Die Datei ist keine Texttabelle. Bitte eine CSV-Datei oder eine Excel-Arbeitsmappe (.xlsx) wählen.',
      );
    }
    if (byte >= 0x80 && byte < 0xA0) {
      if (!_plausibleHigh.contains(byte)) throw _notWindows1252;
      units[i] = _cp1252High[byte - 0x80];
    } else {
      units[i] = byte;
    }
  }
  final text = String.fromCharCodes(units);
  // A quotation mark or ™ inside a word is an umlaut of a DOS code page.
  if (_insideWord.hasMatch(text)) throw _notWindows1252;
  return text;
}

final _insideWord = RegExp(
  '[A-Za-zÀ-ÿ][„“”™][a-zß-ÿ]',
);

/// The separator of [text]: the candidate that splits the first row into the
/// most columns while the other rows agree with it. `null` when no candidate
/// splits anything (a single column).
///
/// A first line `sep=;` (Excel) decides.
String? detectDelimiter(String text) {
  if (_separatorLine.firstMatch(text) case final match?) return match[1];
  final sample = text.length > 65536 ? text.substring(0, 65536) : text;
  String? best;
  var bestConsistent = false;
  var bestColumns = 1;
  for (final delimiter in kCsvDelimiters) {
    final rows = [
      for (final row in _parse(sample, delimiter))
        if (!row.isEmpty) row,
    ];
    // The cut may have split the last row.
    if (sample.length < text.length && rows.length > 1) rows.removeLast();
    if (rows.isEmpty) continue;
    final columns = rows.first.cells.length;
    if (columns < 2) continue;
    final agreeing = rows.where((row) => row.cells.length == columns).length;
    final consistent = agreeing * 2 > rows.length;
    if ((consistent && !bestConsistent) ||
        (consistent == bestConsistent && columns > bestColumns)) {
      best = delimiter;
      bestConsistent = consistent;
      bestColumns = columns;
    }
  }
  return best;
}

final _separatorLine = RegExp(r'^sep=([;,\t|])\r?(?:\n|$)');

/// Reads [text] as CSV separated by [delimiter] (RFC 4180 as spreadsheets
/// write it): a field in quotation marks may hold the separator, line breaks
/// and doubled quotation marks. Rows keep their number; a broken row is
/// marked ([TableRow.problem]) instead of being repaired by a guess.
List<TableRow> parseCsv(String text, String delimiter) {
  final match = _separatorLine.firstMatch(text);
  return _parse(match == null ? text : text.substring(match.end), delimiter);
}

List<TableRow> _parse(String text, String delimiter) {
  const quote = 0x22;
  const lineFeed = 0x0A;
  const carriageReturn = 0x0D;
  final separator = delimiter.codeUnitAt(0);
  final rows = <TableRow>[];
  var cells = <TableCell>[];
  final field = StringBuffer();
  var inQuotes = false;
  var afterQuote = false;
  var fieldStarted = false;
  RowProblem? problem;

  void endField() {
    cells.add(TextCell(field.toString()));
    field.clear();
    afterQuote = false;
    fieldStarted = false;
  }

  void endRow() {
    endField();
    rows.add(TableRow(rows.length + 1, cells, problem: problem));
    cells = <TableCell>[];
    problem = null;
  }

  final length = text.length;
  for (var i = 0; i < length; i++) {
    final unit = text.codeUnitAt(i);
    if (inQuotes) {
      if (unit == quote) {
        if (i + 1 < length && text.codeUnitAt(i + 1) == quote) {
          field.writeCharCode(quote);
          i++;
        } else {
          inQuotes = false;
          afterQuote = true;
        }
      } else if (unit == carriageReturn &&
          i + 1 < length &&
          text.codeUnitAt(i + 1) == lineFeed) {
        // One line break, however the file writes it.
      } else {
        field.writeCharCode(unit == carriageReturn ? lineFeed : unit);
      }
      continue;
    }
    if (unit == quote && !fieldStarted) {
      inQuotes = true;
      fieldStarted = true;
    } else if (unit == separator) {
      endField();
    } else if (unit == carriageReturn) {
      if (i + 1 < length && text.codeUnitAt(i + 1) == lineFeed) i++;
      endRow();
    } else if (unit == lineFeed) {
      endRow();
    } else {
      if (afterQuote) problem = RowProblem.textAfterQuote;
      field.writeCharCode(unit);
      fieldStarted = true;
    }
  }
  if (inQuotes) {
    problem = RowProblem.unterminatedQuote;
    endRow();
  } else if (fieldStarted || field.isNotEmpty || cells.isNotEmpty) {
    endRow();
  }
  return rows;
}

/// Reads CSV [bytes]. With [delimiter] `null` the separator is detected.
TableSheet readCsv(Uint8List bytes, {String? delimiter}) {
  final decoded = decodeTableText(bytes);
  final used = delimiter ?? detectDelimiter(decoded.text) ?? ',';
  return TableSheet.of(
    TableSource.csv,
    parseCsv(decoded.text, used),
    encoding: decoded.encoding,
    delimiter: used,
  );
}

final _formulaStart = RegExp("^'*[=+\\-@\\t\\r]");
final _neutralized = RegExp("^'+[=+\\-@\\t\\r]");
final _plainNumber = RegExp(r'^[+-]\d+(?:[.,]\d+)?$');

/// [text] so that no spreadsheet runs it as a formula: a cell that starts
/// with `=`, `+`, `-`, `@`, a tab or a carriage return gets an apostrophe in
/// front (so does one that already starts with apostrophes before such a
/// character, which keeps [restoreCell] exact). Plain signed numbers such as
/// `-5` stay as they are.
String neutralizeCell(String text) =>
    _formulaStart.hasMatch(text) && !_plainNumber.hasMatch(text)
    ? "'$text"
    : text;

/// The inverse of [neutralizeCell]: the apostrophe in front of a formula
/// character is not part of the text.
String restoreCell(String text) =>
    _neutralized.hasMatch(text) ? text.substring(1) : text;

/// Writes [rows] as CSV separated by [delimiter], with a byte order mark
/// (Excel needs it to read UTF-8) and Windows line ends. Every cell goes
/// through [neutralizeCell].
Uint8List encodeCsv(List<List<String>> rows, {String delimiter = ';'}) {
  final needsQuotes = RegExp('["\\r\\n${RegExp.escape(delimiter)}]|^\\s|\\s\$');
  final buffer = StringBuffer('﻿');
  for (final row in rows) {
    buffer.writeAll([
      for (final cell in row)
        switch (neutralizeCell(cell)) {
          final safe when needsQuotes.hasMatch(safe) =>
            '"${safe.replaceAll('"', '""')}"',
          final safe => safe,
        },
    ], delimiter);
    buffer.write('\r\n');
  }
  return utf8.encode(buffer.toString());
}
