/// Browsers have no files: every export goes through `saveFile` with bytes.
library;

/// Whether exports can be written to a file and saved from there.
const bool savesFromFiles = false;

/// Never called in browsers ([savesFromFiles] is false).
Future<String> newExportFilePath(String fileName) =>
    throw UnsupportedError('Browsers have no files.');

/// Never called in browsers ([savesFromFiles] is false).
Future<bool> saveFileFromPath(
  String fileName,
  String path, {
  required String mimeType,
  String? dialogTitle,
}) => throw UnsupportedError('Browsers have no files.');

/// Never called in browsers ([savesFromFiles] is false).
Future<void> deleteExportFile(String path) async {}
