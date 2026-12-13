import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;

/// Desktop and mobile apps can read a picked folder.
const canPickMemeFolder = true;

/// Reads every file below a picked folder (at most four levels deep).
Future<({String name, Map<String, Uint8List> files})?> readMemeFolder({
  required String dialogTitle,
}) async {
  final uri = await FilePicker.pickDirectory(dialogTitle: dialogTitle);
  if (uri == null) return null;
  // Android hands out content:// addresses that dart:io cannot read.
  if (uri.scheme != 'file' && uri.scheme.isNotEmpty) {
    throw const FileSystemException(
      'Dieser Ordner lässt sich hier nicht lesen. Bitte den Ordner als ZIP importieren.',
    );
  }
  final root = uri.scheme.isEmpty
      ? Directory(uri.path)
      : Directory.fromUri(uri);
  final files = <String, Uint8List>{};
  await for (final entity in root.list(recursive: true, followLinks: false)) {
    if (entity is! File) continue;
    final relative = p.relative(entity.path, from: root.path);
    if (p.split(relative).length > 4) continue;
    files[p.posix.joinAll(p.split(relative))] = await entity.readAsBytes();
  }
  return (name: p.basename(root.path), files: files);
}
