/// Animated meme templates (quiz schema 28): GIFs and silent MP4 loops with
/// a poster; upload, archive, duplicates, box detection and the schema
/// boundary.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/core/data/meme_archive.dart';
import 'package:quizmo/core/data/quiz_import_export.dart';
import 'package:quizmo/core/engine/meme_duplicates.dart';
import 'package:quizmo/core/engine/meme_text_areas.dart';
import 'package:quizmo/core/models/models.dart';

/// An animated GIF of [frames] frames, [width] × [width] ~/ 2 pixels.
Uint8List _gif(int width, {int frames = 3}) {
  final animation = img.Image(width: width, height: width ~/ 2)
    ..clear(img.ColorRgb8(10, 10, 10));
  for (var i = 1; i < frames; i++) {
    animation.addFrame(
      img.Image(width: width, height: width ~/ 2)
        ..clear(img.ColorRgb8(10 + i * 40, 10, 10)),
    );
  }
  return Uint8List.fromList(img.encodeGif(animation));
}

Uint8List _png(int width) => Uint8List.fromList(
  img.encodePng(
    img.Image(width: width, height: width ~/ 2)
      ..clear(img.ColorRgb8(10, 10, 10)),
  ),
);

Uint8List _mp4() => File('test/fixtures/meme_loop.mp4').readAsBytesSync();

MemeImage _video({bool poster = true}) => MemeImage(
  asset: MediaAsset.upload(_mp4(), 'mp4'),
  name: 'loop',
  poster: poster ? MediaAsset.upload(_png(32), 'png') : null,
);

void main() {
  group('video templates', () {
    test('an MP4 is a valid template, with or without poster', () {
      final video = _video();
      expect(video.isVideo, isTrue);
      expect(video.validationErrors, isEmpty);
      expect(video.asset.aspectRatio, 2.0);
      expect(video.stillBytes, video.poster!.bytes);
      expect(_video(poster: false).validationErrors, isEmpty);
      expect(_video(poster: false).stillBytes, isNull);
      expect(MemeImage.fromJson(video.toJson()), video);
    });

    test('a poster must be a still picture of a video', () {
      final onPicture = MemeImage(
        asset: MediaAsset.upload(_png(32), 'png'),
        poster: MediaAsset.upload(_png(16), 'png'),
      );
      expect(onPicture.validationErrors, isNotEmpty);
      final gifPoster = _video().copyWith(
        poster: MediaAsset.upload(_gif(32), 'gif'),
      );
      expect(gifPoster.validationErrors, isNotEmpty);
    });

    test('a folder pairs name.mp4 with name.poster.jpg', () {
      final poster = Uint8List.fromList(
        img.encodeJpg(img.Image(width: 32, height: 16)),
      );
      final archive = memeSetsFromFiles({
        'clips/loop.mp4': _mp4(),
        'clips/loop.poster.jpg': poster,
        'clips/alone.poster.png': _png(20),
      }, fallbackName: 'x');
      final images = archive.sets.single.images;
      expect(images.map((i) => i.name), ['alone.poster', 'loop']);
      final video = images.firstWhere((i) => i.isVideo);
      expect(video.poster!.bytes, poster);
      expect(archive.skipped, isEmpty);
    });

    test('a video template with poster round-trips through the ZIP', () {
      var (lib, set) = const MemeLibrary().createSet(
        'Clips',
        random: math.Random(3),
      );
      lib = lib.addToSet(set.id, [_video()], random: math.Random(4));
      set = lib.sets[set.id]!;
      final incoming = decodeMemeArchive(encodeMemeArchive(lib, [set]))
          .sets
          .single;
      expect(incoming.images.single, _video());
    });

    test('the same video again brings its poster along', () {
      var (lib, set) = const MemeLibrary().createSet(
        'Clips',
        random: math.Random(5),
      );
      lib = lib.addToSet(set.id, [
        _video(poster: false),
      ], random: math.Random(6));
      lib = lib.addToSet(set.id, [_video()], random: math.Random(7));
      expect(lib.images[_video().id]!.poster, isNotNull);
    });

    test('the duplicate merge keeps the video over a larger picture', () {
      final video = _video();
      final png = MemeImage(
        asset: MediaAsset.upload(_png(400), 'png'),
        name: 'p',
      );
      final infos = {
        video.id: memePictureInfo(video.stillBytes!)!,
        png.id: memePictureInfo(png.asset.bytes!)!,
      };
      expect(recommendedMemeToKeep([png, video], infos), video.id);
    });
  });

  group('MediaAsset', () {
    test('accepts GIF bytes with the gif extension', () {
      final asset = MediaAsset.upload(_gif(40), 'gif');
      expect(asset.mimeType, 'image/gif');
      expect(asset.aspectRatio, 2.0);
      expect(MediaAsset.fromJson(asset.toJson()), asset);
    });

    test('rejects other bytes under the gif extension', () {
      expect(
        () => MediaAsset.upload(_png(40), 'gif'),
        throwsA(isA<JsonContractException>()),
      );
    });
  });

  group('meme sets', () {
    test('a folder with a GIF becomes a template with unchanged bytes', () {
      final bytes = _gif(40);
      final archive = memeSetsFromFiles({
        'animiert/tanz.gif': bytes,
        'animiert/notiz.txt': Uint8List.fromList(utf8.encode('x')),
      }, fallbackName: 'x');
      final image = archive.sets.single.images.single;
      expect(image.asset.mimeType, 'image/gif');
      expect(image.asset.bytes, bytes);
      expect(image.validationErrors, isEmpty);
      expect(archive.skipped, ['animiert/notiz.txt']);
    });

    test('a GIF template round-trips through the ZIP', () {
      final gif = MemeImage(
        asset: MediaAsset.upload(_gif(40), 'gif'),
        name: 'tanz',
        boxes: const [
          MemeTextBox(left: 0.1, top: 0.1, right: 0.9, bottom: 0.3),
        ],
      );
      var (lib, set) = const MemeLibrary().createSet(
        'GIFs',
        random: math.Random(1),
      );
      lib = lib.addToSet(set.id, [gif], random: math.Random(2));
      set = lib.sets[set.id]!;
      final incoming = decodeMemeArchive(encodeMemeArchive(lib, [set]))
          .sets
          .single;
      expect(incoming.images.single.asset.mimeType, 'image/gif');
      expect(incoming.images.single.asset.data, gif.asset.data);
      expect(incoming.images.single.boxes, gif.boxes);
    });
  });

  group('first frame', () {
    test('duplicate info reads GIFs and marks animations', () {
      final animated = memePictureInfo(_gif(40))!;
      expect(animated.animated, isTrue);
      expect((animated.width, animated.height), (40, 20));
      expect(memePictureInfo(_gif(40, frames: 1))!.animated, isFalse);
      expect(memePictureInfo(_png(40))!.animated, isFalse);
    });

    test('the duplicate merge keeps the animated GIF over a larger still', () {
      final gif = MemeImage(
        asset: MediaAsset.upload(_gif(40), 'gif'),
        name: 'g',
      );
      final png = MemeImage(
        asset: MediaAsset.upload(_png(400), 'png'),
        name: 'p',
      );
      final infos = {
        gif.id: memePictureInfo(gif.asset.bytes!)!,
        png.id: memePictureInfo(png.asset.bytes!)!,
      };
      expect(recommendedMemeToKeep([png, gif], infos), gif.id);
    });

    test('box detection works on a GIF', () {
      expect(() => suggestMemeTextBoxes(_gif(80)), returnsNormally);
    });
  });

  group('schema 28', () {
    /// The schema 10 media fixture with its picture swapped for a GIF.
    Map<String, Object?> quizWithGif() {
      final quiz = parseQuizImport(
        File('test/fixtures/quiz_v10_with_media.quizmo.json')
            .readAsStringSync(),
      );
      final json = jsonDecode(exportQuizJson(quiz)) as Map<String, Object?>;
      final gif = MediaAsset.upload(_gif(40), 'gif').toJson();
      void swap(Object? value) {
        if (value is Map<String, Object?>) {
          if (value['mimeType'] == 'image/svg+xml') {
            value
              ..clear()
              ..addAll(gif);
            return;
          }
          value.values.forEach(swap);
        } else if (value is List) {
          value.forEach(swap);
        }
      }

      swap(json);
      return json;
    }

    test('is known', () {
      expect(Quiz.currentSchemaVersion, greaterThanOrEqualTo(28));
    });

    test('a schema 28 file may carry GIF media', () {
      final json = quizWithGif();
      final quiz = parseQuizImport(jsonEncode(json));
      expect(quiz.questions.single.media.single.asset!.mimeType, 'image/gif');
      expect(parseQuizImport(exportQuizJson(quiz)), quiz);
    });

    test(
      'an older schema with GIF media is invalid, not an update request',
      () {
        final json = quizWithGif()..['schemaVersion'] = 27;
        expect(
          () => parseQuizImport(jsonEncode(json)),
          throwsA(
            isA<QuizImportException>().having(
              (e) => e,
              'kind',
              isNot(isA<QuizImportUpdateRequiredException>()),
            ),
          ),
        );
      },
    );

    test('schema 27 files without GIFs still import', () {
      final json = jsonDecode(
        exportQuizJson(
          parseQuizImport(
            File('test/fixtures/quiz_v10_with_media.quizmo.json')
                .readAsStringSync(),
          ),
        ),
      ) as Map<String, Object?>;
      json['schemaVersion'] = 27;
      expect(
        parseQuizImport(jsonEncode(json)).schemaVersion,
        Quiz.currentSchemaVersion,
      );
    });
  });
}
