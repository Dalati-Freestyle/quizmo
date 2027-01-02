/// Finds QR codes in the pictures of a live camera (#228). Made for one quick
/// look at many pictures; `qr_picture.dart` takes its time for a single one.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:zxing2/qrcode.dart';

/// One picture of a camera: one byte of brightness per pixel, row by row.
typedef QrFrame = ({int width, int height, Uint8List brightness});

/// Codes looked for in one picture: the invitation stands next to the room
/// code, a guest Wi-Fi may as well.
const _mostCodes = 3;

/// The texts of the QR codes in [frame]; synchronous. Paints over what it
/// found, so [frame] is used up.
List<String> decodeQrFrame(QrFrame frame) {
  final (:width, :height, :brightness) = frame;
  if (width < 1 || height < 1 || brightness.length < width * height) {
    return const [];
  }
  final found = <String>{};
  final pixels = Int8List.sublistView(brightness, 0, width * height);
  for (var i = 0; i < _mostCodes; i++) {
    final result = _decode(pixels, width, height);
    if (result == null) break;
    found.add(result.text);
    _cover(brightness, width, height, result);
  }
  return found.toList();
}

Result? _decode(Int8List pixels, int width, int height) {
  final source = RGBLuminanceSource.crop(
    pixels,
    width,
    height,
    0,
    0,
    width,
    height,
  );
  final hints = DecodeHints()..put(DecodeHintType.tryHarder);
  for (final binarizer in [
    HybridBinarizer(source),
    GlobalHistogramBinarizer(source),
  ]) {
    try {
      return QRCodeReader().decode(BinaryBitmap(binarizer), hints: hints);
    } on ReaderException {
      continue;
    }
  }
  return null;
}

/// Whitens the code of [result], so that it does not hide the next one.
void _cover(Uint8List brightness, int width, int height, Result result) {
  final points = result.resultPoints.nonNulls;
  if (points.isEmpty) return;
  final xs = [for (final point in points) point.x];
  final ys = [for (final point in points) point.y];
  final (left, right) = (xs.reduce(math.min), xs.reduce(math.max));
  final (top, bottom) = (ys.reduce(math.min), ys.reduce(math.max));
  // The points lie inside of the code.
  final edge = math.max(right - left, bottom - top) * 0.2;
  final x1 = math.max(0, (left - edge).floor());
  final x2 = math.min(width, (right + edge).ceil() + 1);
  final y2 = math.min(height, (bottom + edge).ceil() + 1);
  for (var y = math.max(0, (top - edge).floor()); y < y2; y++) {
    if (x1 < x2) brightness.fillRange(y * width + x1, y * width + x2, 255);
  }
}
