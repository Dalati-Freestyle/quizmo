/// Picking and saving meme files (#116): ZIP archives, single pictures and,
/// where the platform allows it, a whole folder.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import '../../core/data/meme_archive_file.dart';

import 'meme_folder.dart';

export 'meme_folder.dart' show canPickMemeFolder;

/// A picked file: its name and bytes.
typedef PickedMemeFile = ({String name, Uint8List bytes});

/// A picked archive: its [path] where the app can read it there (the archive
/// is then read in the background isolate, never held twice), otherwise its
/// [bytes] (browsers).
typedef PickedMemeZip = ({String name, String? path, Uint8List? bytes});

/// Opens a picker for a meme ZIP, `null` on cancel.
Future<PickedMemeZip?> pickMemeZip({required String dialogTitle}) async {
  final file = await FilePicker.pickFile(
    dialogTitle: dialogTitle,
    type: FileType.custom,
    allowedExtensions: const ['zip'],
  );
  if (file == null) return null;
  final path = canReadMemeArchiveFiles ? file.path : null;
  return (
    name: file.name,
    path: path,
    bytes: path == null ? await file.readAsBytes() : null,
  );
}

/// Opens a picker for an AI box file (`quizmo-meme-boxes.json`), `null` on
/// cancel.
Future<String?> pickMemeBoxFile({required String dialogTitle}) async {
  final file = await FilePicker.pickFile(
    dialogTitle: dialogTitle,
    type: FileType.custom,
    allowedExtensions: const ['json'],
  );
  if (file == null) return null;
  return utf8.decode(await file.readAsBytes(), allowMalformed: true);
}

/// Opens a picker for templates (PNG, JPEG, WebP, GIF, MP4 with an optional
/// `name.poster.jpg`), empty on cancel.
Future<List<PickedMemeFile>> pickMemePictures({
  required String dialogTitle,
}) async {
  final files = await FilePicker.pickFiles(
    dialogTitle: dialogTitle,
    type: FileType.custom,
    allowedExtensions: const ['png', 'jpg', 'jpeg', 'webp', 'gif', 'mp4'],
  );
  return [
    for (final file in files)
      (name: file.name, bytes: await file.readAsBytes()),
  ];
}

/// Opens a folder picker and reads every file below it, keyed by its path
/// relative to the folder (`classic/drake.jpg`); `null` on cancel.
Future<({String name, Map<String, Uint8List> files})?> pickMemeFolder({
  required String dialogTitle,
}) => readMemeFolder(dialogTitle: dialogTitle);

/// Saves or downloads [bytes] as [fileName]; `false` on cancel.
Future<bool> saveMemeZip(
  String fileName,
  Uint8List bytes, {
  required String dialogTitle,
}) => saveMemeFile(
  fileName,
  bytes,
  mimeType: 'application/zip',
  dialogTitle: dialogTitle,
);

/// Saves or downloads [bytes] of [mimeType] as [fileName]; `false` on
/// cancel.
Future<bool> saveMemeFile(
  String fileName,
  Uint8List bytes, {
  required String mimeType,
  required String dialogTitle,
}) async {
  final saved = await FilePicker.saveFile(
    dialogTitle: dialogTitle,
    fileName: fileName,
    bytes: bytes,
    mimeType: mimeType,
  );
  // A browser downloads without a dialog and names no path.
  return kIsWeb || saved != null;
}
