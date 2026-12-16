/// Sharing in browsers (Web Share API). Called directly instead of through
/// share_plus, which downloads the file on its own when sharing is refused.
library;

import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter/painting.dart';
import 'package:web/web.dart' as web;

import 'meme_share_outcome.dart';

web.ShareData _data(String name, Uint8List bytes, String mimeType) =>
    web.ShareData(
      files: [
        web.File([bytes.toJS].toJS, name, web.FilePropertyBag(type: mimeType)),
      ].toJS,
    );

/// Whether this browser shares picture files (phones and a few desktop
/// browsers do, on secure pages only).
final bool canShareMemes = () {
  try {
    return web.window.navigator.canShare(
      _data('meme.png', Uint8List(1), 'image/png'),
    );
  } on Object {
    // No Web Share API here.
    return false;
  }
}();

/// Opens the share sheet with the picture [bytes]. Fails when the browser no
/// longer counts the tap (a long export): another tap then works.
Future<MemeShareOutcome> shareMemeFile(
  String fileName,
  Uint8List bytes, {
  required String mimeType,
  Rect? origin,
}) async {
  try {
    await web.window.navigator.share(_data(fileName, bytes, mimeType)).toDart;
    return MemeShareOutcome.shared;
  } on Object catch (error) {
    return '$error'.contains('AbortError')
        ? MemeShareOutcome.dismissed
        : MemeShareOutcome.failed;
  }
}
