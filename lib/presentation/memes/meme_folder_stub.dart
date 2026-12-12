import 'dart:typed_data';

/// Browsers cannot hand over a folder: a ZIP of it works everywhere.
const canPickMemeFolder = false;

Future<({String name, Map<String, Uint8List> files})?> readMemeFolder({
  required String dialogTitle,
}) async => null;
