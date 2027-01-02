/// QR codes as pictures: reading one out of a screenshot or photo and drawing
/// one to copy, save or share.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:image/image.dart' as img;
import 'package:qr_flutter/qr_flutter.dart';
import 'package:zxing2/qrcode.dart';

/// Reads the first QR code in the picture [bytes] on this device, off the UI;
/// `null` when there is none.
Future<String?> readQrPicture(Uint8List bytes) async =>
    (await readQrPictures(bytes)).firstOrNull;

/// Reads every QR code in the picture [bytes] on this device, off the UI: a
/// photo of the host's screen shows the invitation next to the room code.
/// [thorough] takes its time for tilted and noisy photos.
Future<List<String>> readQrPictures(
  Uint8List bytes, {
  bool thorough = false,
}) async {
  try {
    return await compute(
      thorough ? decodeQrTextsThoroughly : decodeQrTexts,
      bytes,
    );
  } on Object {
    return const [];
  }
}

/// Decodes the first QR code in [bytes]; synchronous, run it off the UI.
@visibleForTesting
String? decodeQrText(Uint8List bytes) => decodeQrTexts(bytes).firstOrNull;

/// Decodes the QR codes in [bytes]; synchronous, run it off the UI.
@visibleForTesting
List<String> decodeQrTexts(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return const [];
  final found = <String>{};
  final picture = decoded.hasPalette || decoded.numChannels != 4
      ? decoded.convert(numChannels: 4)
      : decoded;
  final longest = picture.width > picture.height
      ? picture.width
      : picture.height;
  // Phone screenshots are large; the finder patterns survive downscaling. A
  // small code on a large screen needs the full size.
  for (final limit in [1400, 2800]) {
    final image = longest <= limit
        ? picture
        : picture.width >= picture.height
        ? img.copyResize(
            picture,
            width: limit,
            interpolation: img.Interpolation.average,
          )
        : img.copyResize(
            picture,
            height: limit,
            interpolation: img.Interpolation.average,
          );
    // Covered, a code does not hide the next one. Never the original, which
    // the larger size still needs.
    final canvas = identical(image, picture) ? image.clone() : image;
    for (var i = 0; i < _mostCodes; i++) {
      final result = _decode(canvas);
      if (result == null) break;
      found.add(result.text);
      _cover(canvas, result);
    }
    if (longest <= limit) break;
    // A lone code needs no second look at the full size.
    if (found.length > 1) break;
  }
  return found.toList();
}

/// [decodeQrTexts] for a photo that did not give the code asked for: other
/// sizes and angles get past noise and the grid of a screen.
@visibleForTesting
List<String> decodeQrTextsThoroughly(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return const [];
  final found = <String>{};
  for (final limit in [1600, 1200, 900]) {
    final image = img.copyResize(
      decoded.convert(numChannels: 4),
      width: decoded.width >= decoded.height ? limit : null,
      height: decoded.width >= decoded.height ? null : limit,
      interpolation: img.Interpolation.average,
    );
    for (final angle in [0, 30, -35]) {
      final canvas = angle == 0
          ? image.clone()
          : img.copyRotate(
              image,
              angle: angle,
              interpolation: img.Interpolation.linear,
            );
      for (var i = 0; i < _mostCodes; i++) {
        final result = _decode(canvas);
        if (result == null) break;
        found.add(result.text);
        _cover(canvas, result);
      }
      if (found.length > 1) return found.toList();
    }
  }
  return found.toList();
}

/// Codes looked for in one picture.
const _mostCodes = 4;

/// Paints over the code of [result], whose finder patterns are known.
void _cover(img.Image image, Result result) {
  final points = [...result.resultPoints.nonNulls];
  if (points.isEmpty) return;
  var (left, top, right, bottom) = (
    points[0].x,
    points[0].y,
    points[0].x,
    points[0].y,
  );
  for (final point in points) {
    left = math.min(left, point.x);
    right = math.max(right, point.x);
    top = math.min(top, point.y);
    bottom = math.max(bottom, point.y);
  }
  // The points lie inside of the code.
  final edge = math.max(right - left, bottom - top) * 0.2;
  img.fillRect(
    image,
    x1: math.max(0, (left - edge).floor()),
    y1: math.max(0, (top - edge).floor()),
    x2: math.min(image.width - 1, (right + edge).ceil()),
    y2: math.min(image.height - 1, (bottom + edge).ceil()),
    color: img.ColorRgba8(255, 255, 255, 255),
  );
}

Result? _decode(img.Image image) {
  final pixels = image
      .convert(numChannels: 4)
      .getBytes(order: img.ChannelOrder.abgr)
      .buffer
      .asInt32List();
  final source = RGBLuminanceSource(image.width, image.height, pixels);
  final hints = DecodeHints()..put(DecodeHintType.tryHarder);
  for (final bitmap in [
    BinaryBitmap(HybridBinarizer(source)),
    BinaryBitmap(GlobalHistogramBinarizer(source)),
    BinaryBitmap(HybridBinarizer(InvertedLuminanceSource(source))),
  ]) {
    try {
      return QRCodeReader().decode(bitmap, hints: hints);
    } on ReaderException {
      continue;
    }
  }
  return null;
}

/// The QR code of [text] as a PNG, black on white with the quiet zone readers
/// need.
Future<Uint8List> drawQrPicture(String text, {double side = 720}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  final margin = side * 0.08;
  canvas.drawRect(
    Offset.zero & Size.square(side),
    Paint()..color = const Color(0xFFFFFFFF),
  );
  canvas.translate(margin, margin);
  QrPainter(
    data: text,
    version: QrVersions.auto,
    gapless: true,
    eyeStyle: const QrEyeStyle(
      eyeShape: QrEyeShape.square,
      color: Color(0xFF000000),
    ),
    dataModuleStyle: const QrDataModuleStyle(
      dataModuleShape: QrDataModuleShape.square,
      color: Color(0xFF000000),
    ),
  ).paint(canvas, Size.square(side - 2 * margin));
  final picture = recorder.endRecording();
  final image = await picture.toImage(side.round(), side.round());
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  } finally {
    image.dispose();
    picture.dispose();
  }
}
