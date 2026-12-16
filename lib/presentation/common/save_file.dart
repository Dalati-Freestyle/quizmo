/// The one way to save a file from the app (exports, reports, memes).
library;

import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

/// Saves (apps) or downloads (browsers) [bytes] as [fileName]. Returns
/// `false` when the person closed the save dialog.
///
/// Never ask [FilePicker] directly: a browser downloads without a dialog and
/// names no path, which looks like a cancelled export there.
Future<bool> saveFile(
  String fileName,
  Uint8List bytes, {
  required String mimeType,
  String? dialogTitle,
}) async {
  final path = await FilePicker.saveFile(
    dialogTitle: dialogTitle,
    fileName: fileName,
    bytes: bytes,
    mimeType: mimeType,
  );
  return kIsWeb || path != null;
}
