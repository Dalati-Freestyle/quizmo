/// Reads a picked file as a table (#105), whatever it is: an Excel workbook
/// or CSV text. The content decides, not the file name.
library;

import 'dart:typed_data';

import 'csv_table.dart';
import 'table_data.dart';
import 'xlsx_table.dart';

export 'csv_table.dart';
export 'table_data.dart';
export 'xlsx_table.dart';

/// The table in [bytes]. [delimiter] overrides the detected separator of a
/// CSV file. Throws a [TableFileException] when the file is no table that
/// can be read with certainty.
TableSheet readTableFile(Uint8List bytes, {String? delimiter}) {
  if (bytes.isEmpty) {
    throw const TableFileException('Die Datei ist leer.');
  }
  if (looksLikeOldExcel(bytes)) {
    throw const TableFileException(
      'Das alte Excel-Format (.xls) und kennwortgeschützte Arbeitsmappen werden nicht gelesen. Bitte als „Excel-Arbeitsmappe (*.xlsx)“ ohne Kennwort oder als CSV speichern.',
    );
  }
  if (looksLikeZip(bytes)) return readXlsx(bytes);
  final sheet = readCsv(bytes, delimiter: delimiter);
  if (sheet.rows.length > kMaxTableRows) {
    throw const TableFileException(
      'Die Tabelle hat mehr als {0} Zeilen. Bitte in mehrere Dateien aufteilen.',
      [kMaxTableRows],
    );
  }
  return sheet;
}
