/// Apps: exports are written to a temporary file and copied from there.
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'save_file.dart';

/// Whether exports can be written to a file and saved from there.
const bool savesFromFiles = true;

const _channel = MethodChannel('quizmo/system');

/// A fresh path in a temporary folder of its own for the export [fileName].
Future<String> newExportFilePath(String fileName) async {
  final folder = await Directory.systemTemp.createTemp('quizmo-export-');
  return p.join(folder.path, fileName);
}

/// Saves the file at [path] as [fileName]; `false` when the person closed the
/// save dialog.
///
/// Android copies the file in its own save dialog as a stream: the file
/// picker would send all bytes through the method channel at once, which
/// ends a large export with "Out of Memory" (#210). Desktop systems write the
/// bytes in Dart and have the memory for it.
Future<bool> saveFileFromPath(
  String fileName,
  String path, {
  required String mimeType,
  String? dialogTitle,
}) async {
  if (Platform.isAndroid) {
    final saved = await _channel.invokeMethod<bool>('saveFileFromPath', {
      'path': path,
      'name': fileName,
      'mimeType': mimeType,
    });
    return saved ?? false;
  }
  return saveFile(
    fileName,
    await File(path).readAsBytes(),
    mimeType: mimeType,
    dialogTitle: dialogTitle,
  );
}

/// Removes the temporary export at [path] together with its folder.
Future<void> deleteExportFile(String path) async {
  try {
    await File(path).parent.delete(recursive: true);
  } on FileSystemException {
    // A leftover in the temporary folder is cleaned up by the system.
  }
}
