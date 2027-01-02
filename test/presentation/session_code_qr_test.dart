/// The room code survives the way people take it: a QR code on the screen,
/// a screenshot of the whole window, scaled and saved as JPEG by a messenger.
library;

import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:qr_flutter/qr_flutter.dart';
import 'package:quizmo/core/crypto/session_code.dart';
import 'package:quizmo/core/crypto/streaming_aead.dart';
import 'package:quizmo/presentation/common/qr_picture.dart';

void main() {
  test('a tilted photo with the invitation beside it gives both', () async {
    final code = RoomCode(
      server: Uri.parse('https://quiz.example.com'),
      room: 'AbCdEfGhIjKlMnOpQrStUvWxYz012345',
      key: randomBytes(32),
    );
    const invitation =
        'https://quiz.example.com/rooms/AbCdEfGhIjKlMnOpQrStUvWxYz012345?sealed=1';
    final screen = img.Image(width: 1500, height: 900, numChannels: 4)
      ..clear(img.ColorRgba8(60, 64, 72, 255));
    for (final (text, x) in [(invitation, 60), (code.text, 800)]) {
      final qr = img.decodePng(await drawQrPicture(text, side: 520))!;
      img.compositeImage(screen, qr, dstX: x, dstY: 190);
    }
    final photo = img.encodeJpg(
      img.copyRotate(
        screen,
        angle: 24,
        interpolation: img.Interpolation.linear,
      ),
      quality: 80,
    );
    expect(
      {...decodeQrTexts(photo), ...decodeQrTextsThoroughly(photo)},
      {invitation, code.text},
    );
  });

  test('a code is read out of a screenshot and a messenger picture', () async {
    final server = Uri.parse('https://a-rather-long-name.example.com');
    const room = 'AbCdEfGhIjKlMnOpQrStUvWxYz012345';
    for (final code in [
      RoomCode(server: server, room: room, key: randomBytes(32)),
      ScreenCode.random(server: server, room: room),
    ]) {
      final data = await QrPainter(
        data: code.text,
        version: QrVersions.auto,
        eyeStyle: const QrEyeStyle(
          eyeShape: QrEyeShape.square,
          color: Color(0xFF000000),
        ),
        dataModuleStyle: const QrDataModuleStyle(
          dataModuleShape: QrDataModuleShape.square,
          color: Color(0xFF000000),
        ),
      ).toImageData(420, format: ui.ImageByteFormat.png);
      final qr = img.decodePng(data!.buffer.asUint8List())!;
      final screen = img.Image(width: 1920, height: 1080)
        ..clear(img.ColorRgb8(30, 24, 48));
      img.fillRect(
        screen,
        x1: 1100,
        y1: 300,
        x2: 1580,
        y2: 780,
        color: img.ColorRgb8(255, 255, 255),
      );
      img.compositeImage(screen, qr, dstX: 1130, dstY: 330);
      final screenshot = img.encodePng(screen);
      expect(SessionCode.tryParse(decodeQrText(screenshot)!), code);
      final sent = img.encodeJpg(
        img.copyResize(screen, width: 1600),
        quality: 70,
      );
      expect(SessionCode.tryParse(decodeQrText(sent)!), code);
    }
  });
}
