/// Time and peak memory of the duplicate check over a large meme library
/// (#159), with made-up JPEG pictures:
///
/// ```text
/// dart run tool/bench/meme_duplicates_bench.dart [pictures]
/// ```
library;

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:quizmo/core/data/background.dart';
import 'package:quizmo/core/data/meme_duplicate_scan.dart';
import 'package:quizmo/core/engine/meme_duplicates.dart';
import 'package:quizmo/core/models/models.dart';

MemeImage _picture(Random random) {
  final image = img.Image(width: 1000, height: 800);
  img.fill(image, color: img.ColorRgb8(random.nextInt(256), 120, 90));
  for (var i = 0; i < 60; i++) {
    final x = random.nextInt(1000);
    final y = random.nextInt(800);
    img.fillRect(
      image,
      x1: x,
      y1: y,
      x2: min(999, x + 40 + random.nextInt(300)),
      y2: min(799, y + 40 + random.nextInt(300)),
      color: img.ColorRgb8(
        random.nextInt(256),
        random.nextInt(256),
        random.nextInt(256),
      ),
    );
  }
  return MemeImage(
    asset: MediaAsset.upload(
      Uint8List.fromList(img.encodeJpg(image, quality: 85)),
      'jpg',
    ),
    name: 'meme',
  );
}

Future<void> main(List<String> args) async {
  final count = args.isEmpty ? 3000 : int.parse(args.first);
  final random = Random(1);
  // 100 different pictures are enough; every one is decoded again.
  final pictures = [for (var i = 0; i < 100; i++) _picture(random)];
  final images = [for (var i = 0; i < count; i++) pictures[i % 100]];
  final watch = Stopwatch()..start();
  await scanMemePictures(images);
  final scan = watch.elapsedMilliseconds;
  final infos = {
    for (var i = 0; i < count; i++)
      '$i': MemePictureInfo(
        hash: Uint8List.fromList([
          for (var b = 0; b < 8; b++) random.nextInt(256),
        ]),
        width: 1,
        height: 1,
      ),
  };
  watch.reset();
  await findSimilarMemePairs(infos);
  stdout.writeln(
    '$count pictures, $backgroundWorkers workers: read $scan ms, '
    'compared ${watch.elapsedMilliseconds} ms, peak RSS '
    '${(ProcessInfo.maxRss / 1e6).round()} MB',
  );
  exit(0);
}
