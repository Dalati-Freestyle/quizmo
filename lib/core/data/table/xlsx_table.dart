/// Excel workbooks (`.xlsx`) as tables (#105): the first sheet with shared
/// and inline strings, numbers and truth values as typed cells. Read
/// straight from the zip and its XML (`archive` and `xml`, both pure Dart),
/// so it works in the browser too. A small writer produces the template.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import 'table_data.dart';

/// More rows or columns than this are refused instead of cut off.
const kMaxTableRows = 20000;
const kMaxTableColumns = 200;

/// A part of the workbook larger than this is refused (64 MiB unpacked).
const _maxPartBytes = 64 * 1024 * 1024;

const _notAWorkbook = TableFileException(
  'Die Datei ist keine lesbare Excel-Arbeitsmappe (.xlsx). Bitte in Excel als „Excel-Arbeitsmappe (*.xlsx)“ oder als CSV speichern.',
);

/// Whether [bytes] start like a zip archive, which every `.xlsx` is.
bool looksLikeZip(Uint8List bytes) =>
    bytes.length >= 4 &&
    bytes[0] == 0x50 &&
    bytes[1] == 0x4B &&
    bytes[2] == 0x03 &&
    bytes[3] == 0x04;

/// Whether [bytes] start like an old `.xls` workbook (or an encrypted
/// `.xlsx`, which uses the same container).
bool looksLikeOldExcel(Uint8List bytes) =>
    bytes.length >= 8 &&
    bytes[0] == 0xD0 &&
    bytes[1] == 0xCF &&
    bytes[2] == 0x11 &&
    bytes[3] == 0xE0 &&
    bytes[4] == 0xA1 &&
    bytes[5] == 0xB1 &&
    bytes[6] == 0x1A &&
    bytes[7] == 0xE1;

/// Reads the first sheet of the workbook [bytes].
TableSheet readXlsx(Uint8List bytes) {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } on Object {
    throw _notAWorkbook;
  }
  try {
    return _read(archive);
  } on TableFileException {
    rethrow;
  } on Object {
    // Broken XML or an unexpected structure: nothing is taken over.
    throw _notAWorkbook;
  }
}

XmlDocument? _part(Archive archive, String name) {
  final file = archive.findFile(name);
  if (file == null || !file.isFile) return null;
  if (file.size > _maxPartBytes) {
    throw const TableFileException(
      'Die Arbeitsmappe ist zu groß für den Import. Bitte die Fragen in eine eigene, kleinere Datei kopieren.',
    );
  }
  return XmlDocument.parse(utf8.decode(file.content));
}

Iterable<XmlElement> _children(XmlElement parent, String name) =>
    parent.childElements.where((child) => child.name.local == name);

XmlElement? _child(XmlElement parent, String name) =>
    _children(parent, name).firstOrNull;

TableSheet _read(Archive archive) {
  final workbook = _part(archive, 'xl/workbook.xml');
  if (workbook == null) throw _notAWorkbook;
  final sheets = [
    for (final list in _children(workbook.rootElement, 'sheets'))
      ..._children(list, 'sheet'),
  ];
  if (sheets.isEmpty) throw _notAWorkbook;
  final first = sheets.first;
  final relation = first.attributes
      .where((a) => a.name.local == 'id' && a.name.prefix != null)
      .firstOrNull
      ?.value;
  var path = 'xl/worksheets/sheet1.xml';
  final relations = _part(archive, 'xl/_rels/workbook.xml.rels');
  if (relations != null && relation != null) {
    for (final entry in _children(relations.rootElement, 'Relationship')) {
      if (entry.getAttribute('Id') != relation) continue;
      final target = entry.getAttribute('Target') ?? '';
      if (target.isEmpty) break;
      path = target.startsWith('/') ? target.substring(1) : 'xl/$target';
    }
  }
  final sheet = _part(archive, path);
  if (sheet == null) throw _notAWorkbook;
  final strings = _sharedStrings(_part(archive, 'xl/sharedStrings.xml'));
  final dateStyles = _dateStyles(_part(archive, 'xl/styles.xml'));

  final rows = <TableRow>[];
  var nextRow = 1;
  for (final data in _children(sheet.rootElement, 'sheetData')) {
    for (final row in _children(data, 'row')) {
      final number = int.tryParse(row.getAttribute('r') ?? '') ?? nextRow;
      nextRow = number + 1;
      final cells = <TableCell>[];
      var nextColumn = 0;
      for (final cell in _children(row, 'c')) {
        final column = _column(cell.getAttribute('r')) ?? nextColumn;
        nextColumn = column + 1;
        final value = _cell(cell, strings, dateStyles);
        if (value.isEmpty) continue;
        if (column >= kMaxTableColumns) {
          throw const TableFileException(
            'Die Tabelle hat mehr als {0} Spalten. Bitte nur die Spalten der Vorlage verwenden.',
            [kMaxTableColumns],
          );
        }
        while (cells.length < column) {
          cells.add(TextCell.empty);
        }
        cells.add(value);
      }
      if (cells.isEmpty) continue;
      rows.add(TableRow(number, cells));
      if (rows.length > kMaxTableRows) {
        throw const TableFileException(
          'Die Tabelle hat mehr als {0} Zeilen. Bitte in mehrere Dateien aufteilen.',
          [kMaxTableRows],
        );
      }
    }
  }
  return TableSheet.of(
    TableSource.xlsx,
    rows,
    sheetName: first.getAttribute('name'),
    sheetCount: sheets.length,
  );
}

/// The zero based column of a cell reference such as `B7`.
int? _column(String? reference) {
  if (reference == null) return null;
  var column = 0;
  var letters = 0;
  for (final unit in reference.codeUnits) {
    final value = unit >= 0x61 ? unit - 0x20 : unit;
    if (value < 0x41 || value > 0x5A) break;
    column = column * 26 + (value - 0x40);
    letters++;
  }
  return letters == 0 ? null : column - 1;
}

final _escaped = RegExp(r'_x([0-9A-Fa-f]{4})_');

/// The text of a string item: its own text or its formatted runs, without
/// phonetic hints. Excel writes control characters as `_x000D_`.
String _stringOf(XmlElement item) {
  final buffer = StringBuffer();
  for (final child in item.childElements) {
    switch (child.name.local) {
      case 't':
        buffer.write(child.innerText);
      case 'r':
        for (final text in _children(child, 't')) {
          buffer.write(text.innerText);
        }
    }
  }
  return buffer
      .toString()
      .replaceAllMapped(
        _escaped,
        (match) => String.fromCharCode(int.parse(match[1]!, radix: 16)),
      )
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n');
}

List<String> _sharedStrings(XmlDocument? document) => document == null
    ? const []
    : [
        for (final item in _children(document.rootElement, 'si'))
          _stringOf(item),
      ];

/// Number formats Excel builds in for dates and times.
bool _builtInDate(int id) =>
    (id >= 14 && id <= 22) ||
    (id >= 27 && id <= 36) ||
    (id >= 45 && id <= 47) ||
    (id >= 50 && id <= 58);

final _formatLiterals = RegExp(r'"[^"]*"|\[[^\]]*\]|\\.|_.|\*.');
final _dateLetters = RegExp('[dmyhs]', caseSensitive: false);

/// The cell styles (indexes of `cellXfs`) that show a date or a time.
Set<int> _dateStyles(XmlDocument? document) {
  if (document == null) return const {};
  final root = document.rootElement;
  final custom = <int>{};
  for (final formats in _children(root, 'numFmts')) {
    for (final format in _children(formats, 'numFmt')) {
      final id = int.tryParse(format.getAttribute('numFmtId') ?? '');
      final code = (format.getAttribute('formatCode') ?? '').replaceAll(
        _formatLiterals,
        '',
      );
      if (id != null && _dateLetters.hasMatch(code)) custom.add(id);
    }
  }
  final styles = <int>{};
  final formats = _child(root, 'cellXfs');
  if (formats == null) return styles;
  var index = 0;
  for (final format in _children(formats, 'xf')) {
    final id = int.tryParse(format.getAttribute('numFmtId') ?? '') ?? 0;
    if (_builtInDate(id) || custom.contains(id)) styles.add(index);
    index++;
  }
  return styles;
}

TableCell _cell(XmlElement cell, List<String> strings, Set<int> dateStyles) {
  final type = cell.getAttribute('t') ?? 'n';
  final value = _child(cell, 'v')?.innerText ?? '';
  // The cell type is the tag of the file format: a deserialization boundary.
  switch (type) {
    case 's':
      final index = int.tryParse(value.trim());
      if (index == null || index < 0 || index >= strings.length) {
        throw _notAWorkbook;
      }
      return TextCell(strings[index]);
    case 'inlineStr':
      final item = _child(cell, 'is');
      return item == null ? TextCell.empty : TextCell(_stringOf(item));
    case 'str':
      return TextCell(value);
    case 'b':
      return value.trim().isEmpty
          ? TextCell.empty
          : BoolCell(value.trim() == '1');
    case 'e':
      return UnreadableCell(CellProblem.formulaError, value);
    case 'd':
      return UnreadableCell(CellProblem.date, value);
    case 'n':
      if (value.trim().isEmpty) return TextCell.empty;
      final style = int.tryParse(cell.getAttribute('s') ?? '');
      if (style != null && dateStyles.contains(style)) {
        return UnreadableCell(CellProblem.date, value);
      }
      final number = double.tryParse(value.trim());
      if (number == null || !number.isFinite) throw _notAWorkbook;
      return NumberCell(number);
    default:
      throw _notAWorkbook;
  }
}

String _xmlText(String text) {
  final buffer = StringBuffer();
  for (final rune in text.runes) {
    switch (rune) {
      case 0x26:
        buffer.write('&amp;');
      case 0x3C:
        buffer.write('&lt;');
      case 0x3E:
        buffer.write('&gt;');
      case 0x22:
        buffer.write('&quot;');
      case 0x09 || 0x0A:
        buffer.writeCharCode(rune);
      case < 0x20 || 0xFFFE || 0xFFFF:
        // Not allowed in XML; Excel's own notation.
        buffer.write(
          '_x${rune.toRadixString(16).toUpperCase().padLeft(4, '0')}_',
        );
      default:
        buffer.writeCharCode(rune);
    }
  }
  return buffer.toString();
}

/// Writes [rows] as a workbook with one sheet named [sheetName]. Text cells
/// are stored as text, so Excel never reads one as a formula.
Uint8List encodeXlsx(
  List<List<TableCell>> rows, {
  String sheetName = 'Quizmo',
}) {
  final sheet = StringBuffer(
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
    '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
    '<sheetData>',
  );
  for (final (rowIndex, row) in rows.indexed) {
    sheet.write('<row r="${rowIndex + 1}">');
    for (final (column, cell) in row.indexed) {
      if (cell.isEmpty) continue;
      final reference = '${columnLetters(column)}${rowIndex + 1}';
      sheet.write(switch (cell) {
        TextCell(:final text) =>
          '<c r="$reference" t="inlineStr"><is>'
              '<t xml:space="preserve">${_xmlText(text)}</t></is></c>',
        NumberCell(:final value) => '<c r="$reference"><v>$value</v></c>',
        BoolCell(:final value) =>
          '<c r="$reference" t="b"><v>${value ? 1 : 0}</v></c>',
        UnreadableCell(:final raw) =>
          '<c r="$reference" t="inlineStr"><is>'
              '<t xml:space="preserve">${_xmlText(raw)}</t></is></c>',
      });
    }
    sheet.write('</row>');
  }
  sheet.write('</sheetData></worksheet>');
  const header = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n';
  final parts = {
    '[Content_Types].xml':
        '$header<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
        '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
        '</Types>',
    '_rels/.rels':
        '$header<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
        '</Relationships>',
    'xl/workbook.xml':
        '$header<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
        '<sheets><sheet name="${_xmlText(sheetName)}" sheetId="1" r:id="rId1"/></sheets>'
        '</workbook>',
    'xl/_rels/workbook.xml.rels':
        '$header<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>'
        '</Relationships>',
    'xl/worksheets/sheet1.xml': sheet.toString(),
  };
  final archive = Archive();
  for (final MapEntry(key: name, value: content) in parts.entries) {
    archive.addFile(ArchiveFile.bytes(name, utf8.encode(content)));
  }
  return ZipEncoder().encodeBytes(archive);
}
