/// QR codes as pictures: reading one out of a screenshot or photo and drawing
/// one to copy, save or share.
library;

import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:image/image.dart' as img;
import 'package:qr_flutter/qr_flutter.dart';
import 'package:zxing2/qrcode.dart';

/// Reads the first QR code in the picture [bytes] on this device, off the UI;
/// `null` when there is none.
Future<String?> readQrPicture(Uint8List bytes) async {
  try {
    return await compute(decodeQrText, bytes);
  } on Object {
    return null;
  }
}

/// Decodes the first QR code in [bytes]; synchronous, run it off the UI.
@visibleForTesting
String? decodeQrText(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;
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
    if (_decode(image) case final text?) return text;
    if (longest <= limit) break;
  }
  return null;
}

String? _decode(img.Image image) {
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
      return QRCodeReader().decode(bitmap, hints: hints).text;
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
