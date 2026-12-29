/// Pictures in the clipboard of browsers.
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

bool _has(bool Function() probe) {
  try {
    return probe();
  } on Object {
    return false;
  }
}

/// Whether [readClipboardPicture] can find a picture on this device. The
/// clipboard exists on secure pages only.
final bool readsClipboardPictures = _has(() => web.window.isSecureContext);

/// Whether [copyPicture] works on this device.
final bool copiesPictures = _has(() => web.window.isSecureContext);

Future<Uint8List> _bytesOf(web.Blob blob) async =>
    (await blob.arrayBuffer().toDart).toDart.asUint8List();

/// The picture in the clipboard, or `null` when there is none or the browser
/// (or the person it asks) refuses.
Future<Uint8List?> readClipboardPicture() async {
  try {
    final items = (await web.window.navigator.clipboard.read().toDart).toDart;
    for (final item in items) {
      for (final type in item.types.toDart) {
        if (!type.toDart.startsWith('image/')) continue;
        return await _bytesOf(await item.getType(type.toDart).toDart);
      }
    }
  } on Object {
    // No picture, or not allowed.
  }
  return null;
}

/// Puts the [png] picture into the clipboard.
Future<bool> copyPicture(Uint8List png) async {
  try {
    final blob = web.Blob(
      [png.toJS].toJS,
      web.BlobPropertyBag(type: 'image/png'),
    );
    final item = web.ClipboardItem({'image/png': blob}.jsify()! as JSObject);
    await web.window.navigator.clipboard.write([item].toJS).toDart;
    return true;
  } on Object {
    return false;
  }
}

/// Pictures and texts pasted with Ctrl+V or dropped on the page. Returns how
/// to stop.
void Function() listenForPastes({
  required void Function(Uint8List picture) onPicture,
  required void Function(String text) onText,
}) {
  Future<bool> take(web.DataTransfer? data) async {
    if (data == null) return false;
    for (var i = 0; i < data.files.length; i++) {
      final file = data.files.item(i);
      if (file == null || !file.type.startsWith('image/')) continue;
      onPicture(await _bytesOf(file));
      return true;
    }
    final text = data.getData('text/plain');
    if (text.isNotEmpty) onText(text);
    return false;
  }

  final paste = ((web.ClipboardEvent event) {
    unawaited(take(event.clipboardData));
  }).toJS;
  final over = ((web.DragEvent event) => event.preventDefault()).toJS;
  final drop = ((web.DragEvent event) {
    // Otherwise the browser would leave the game and open the picture.
    event.preventDefault();
    unawaited(take(event.dataTransfer));
  }).toJS;
  web.document
    ..addEventListener('paste', paste)
    ..addEventListener('dragover', over)
    ..addEventListener('drop', drop);
  return () => web.document
    ..removeEventListener('paste', paste)
    ..removeEventListener('dragover', over)
    ..removeEventListener('drop', drop);
}
