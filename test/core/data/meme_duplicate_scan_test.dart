/// The duplicate check's background work in **real** isolates (#159): the
/// test configuration runs background work inline, which hid that the page
/// sent its whole widget tree along.
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/core/data/background.dart';
import 'package:quizmo/core/data/meme_duplicate_scan.dart';
import 'package:quizmo/core/models/models.dart';

/// A striped picture; [seed] decides the stripes, [size] only the pixels.
MemeImage _picture(int seed, {int size = 72, String? name}) {
  final image = img.Image(width: size, height: size);
  for (final pixel in image) {
    final column = pixel.x * 9 ~/ size;
    final row = pixel.y * 8 ~/ size;
    final value = ((seed * 7919 + column * 104729 + row * 1299709) % 251);
    pixel.setRgb(value, value, value);
  }
  return MemeImage(
    asset: MediaAsset.upload(Uint8List.fromList(img.encodePng(image)), 'png'),
    name: name ?? 'meme$seed',
  );
}

void main() {
  setUp(() => runBackgroundWorkInline = false);
  tearDown(() => runBackgroundWorkInline = true);

  test('reads every picture, keeps the order and reports progress', () async {
    final images = [for (var i = 0; i < 70; i++) _picture(i)];
    final progress = <int>[];
    final infos = await scanMemePictures(images, onProgress: progress.add);
    expect(infos.keys, [for (final image in images) image.id]);
    expect(progress.last, 70);
    expect(progress, [...progress]..sort());
  });

  test('finds the same picture in another size', () async {
    final small = _picture(3);
    final large = _picture(3, size: 144);
    final infos = await scanMemePictures([small, _picture(200), large]);
    final pairs = await findSimilarMemePairs(infos);
    expect(
      [
        for (final p in pairs)
          if (p.distance == 0) (p.a, p.b),
      ],
      [(0, 2)],
    );
  });

  test('stops once cancelled', () async {
    var calls = 0;
    final infos = await scanMemePictures([
      for (var i = 0; i < 70; i++) _picture(i),
    ], cancelled: () => calls++ >= 1);
    expect(infos.length, lessThan(70));
  });
}
