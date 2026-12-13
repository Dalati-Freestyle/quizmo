import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/core/data/meme_gif.dart';

Uint8List _twoFrameGif() {
  final first = img.Image(width: 40, height: 20)
    ..clear(img.ColorRgb8(200, 0, 0))
    ..frameDuration = 120;
  final second = img.Image(width: 40, height: 20)
    ..clear(img.ColorRgb8(0, 0, 200))
    ..frameDuration = 80;
  first.addFrame(second);
  return img.encodeGif(first);
}

Uint8List _overlay(int width, int height) {
  // A white bar over the upper half, transparent elsewhere.
  final overlay = img.Image(width: width, height: height, numChannels: 4);
  img.fillRect(
    overlay,
    x1: 0,
    y1: 0,
    x2: width - 1,
    y2: height ~/ 2 - 1,
    color: img.ColorRgba8(255, 255, 255, 255),
  );
  return img.encodePng(overlay);
}

void main() {
  test('every frame keeps its timing and gets the texts (#147)', () {
    final gif = composeMemeGif(_twoFrameGif(), _overlay(40, 20))!;
    final decoded = img.decodeGif(gif)!;
    expect(decoded.numFrames, 2);
    expect(decoded.frames[0].frameDuration, 120);
    expect(decoded.frames[1].frameDuration, 80);
    for (final frame in decoded.frames) {
      final top = frame.getPixel(20, 2);
      expect([top.r, top.g, top.b], everyElement(greaterThan(240)));
    }
    final bottom0 = decoded.frames[0].getPixel(20, 17);
    final bottom1 = decoded.frames[1].getPixel(20, 17);
    expect(bottom0.r, greaterThan(150));
    expect(bottom1.b, greaterThan(150));
  });

  test('captured video frames become an animated GIF', () {
    final red = Uint8List(10 * 10 * 4);
    for (var i = 0; i < red.length; i += 4) {
      red[i] = 255;
      red[i + 3] = 255;
    }
    final gif = composeMemeGifFromFrames(
      [red, red, red],
      width: 10,
      height: 10,
      frameDurationMs: 100,
      overlayPng: _overlay(10, 10),
    )!;
    final decoded = img.decodeGif(gif)!;
    expect(decoded.numFrames, 3);
    expect(decoded.frames.first.frameDuration, 100);
  });

  test('large templates are exported at a shareable size', () {
    expect(memeGifSize(1920, 1080), (width: 480, height: 270));
    expect(memeGifSize(300, 200), (width: 300, height: 200));
  });

  test('broken data gives no GIF', () {
    expect(composeMemeGif(Uint8List(10), _overlay(4, 4)), isNull);
    expect(
      composeMemeGifFromFrames(
        const [],
        width: 1,
        height: 1,
        frameDurationMs: 100,
        overlayPng: _overlay(1, 1),
      ),
      isNull,
    );
  });
}
