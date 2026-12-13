/// File picker transfers shared by native and browser platforms.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import '../../../core/data/quiz_import_export.dart';
import '../../../core/models/models.dart';

/// Opens a picker and returns a quiz document, or `null` on cancel.
Future<String?> pickQuizJson({
  String dialogTitle = 'Import Quizmo quiz (including media)',
}) async {
  final file = await FilePicker.pickFile(
    dialogTitle: dialogTitle,
    type: FileType.custom,
    allowedExtensions: const ['json'],
  );
  if (file == null) return null;
  return decodeQuizFile(await file.readAsBytes());
}

/// Opens a picker; the returned file is read only when asked, so a
/// progress dialog can show while a large file loads (#125).
Future<({String name, Future<String> Function() read})?> pickQuizFile({
  String dialogTitle = 'Import Quizmo quiz (including media)',
}) async {
  final file = await FilePicker.pickFile(
    dialogTitle: dialogTitle,
    type: FileType.custom,
    allowedExtensions: const ['json'],
  );
  if (file == null) return null;
  return (
    name: file.name,
    read: () async => decodeQuizFile(await file.readAsBytes()),
  );
}

/// Saves or downloads a complete quiz file, returning `false` on cancel.
Future<bool> exportQuizFile(
  Quiz quiz, {
  String dialogTitle = 'Export Quizmo quiz (including media)',
}) async {
  final saved = await FilePicker.saveFile(
    dialogTitle: dialogTitle,
    fileName: '${_fileStem(quiz.name)}.quizmo.json',
    bytes: utf8.encode(exportQuizJson(quiz)),
    mimeType: 'application/json',
  );
  return saved != null;
}

/// Saves or downloads [contents] as [fileName] (e.g. the question pool),
/// returning `false` on cancel.
Future<bool> exportJsonFile(
  String fileName,
  String contents, {
  required String dialogTitle,
}) async {
  final saved = await FilePicker.saveFile(
    dialogTitle: dialogTitle,
    fileName: fileName,
    bytes: utf8.encode(contents),
    mimeType: 'application/json',
  );
  return saved != null;
}

/// Opens a picker for a table (CSV or Excel, #105); the bytes are read only
/// when asked. `null` on cancel.
Future<({String name, Future<Uint8List> Function() read})?> pickTableFile({
  required String dialogTitle,
}) async {
  final file = await FilePicker.pickFile(
    dialogTitle: dialogTitle,
    type: FileType.custom,
    allowedExtensions: const ['csv', 'xlsx', 'txt', 'tsv'],
  );
  if (file == null) return null;
  return (name: file.name, read: file.readAsBytes);
}

/// Saves or downloads [bytes] as [fileName], returning `false` on cancel.
Future<bool> exportBytesFile(
  String fileName,
  Uint8List bytes, {
  required String dialogTitle,
  required String mimeType,
}) async {
  final saved = await FilePicker.saveFile(
    dialogTitle: dialogTitle,
    fileName: fileName,
    bytes: bytes,
    mimeType: mimeType,
  );
  return saved != null;
}

String _fileStem(String name) {
  final stem = name.trim().replaceAll(RegExp('[^a-zA-Z0-9_-]+'), '-');
  return stem.isEmpty ? 'quiz' : stem;
}
