/// Moving memes saved as H.264 videos: size, crop, texts, number of frames and
/// what happens where no video can be made.
///
/// The encoders of the devices are native. The last group runs the one of
/// Windows when `QUIZMO_MEDIA_DLL` names a library built from
/// `windows/runner/meme_video.cpp`, `video_frames.cpp` and `video_reader.cpp`.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/core/data/meme_library_repository.dart';
import 'package:quizmo/core/data/mp4.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/memes/meme_library_access.dart';
import 'package:quizmo/presentation/memes/meme_render.dart';
import 'package:quizmo/presentation/memes/meme_video_encoder.dart';
import 'package:quizmo/presentation/memes/meme_video_frames_io.dart';

import '../helpers/fake_meme_video_encoder.dart';

/// A GIF of plain [colors]; its right half is always blue.
MemeImage _gif(
  List<img.Color> colors, {
  int width = 120,
  int height = 80,
  int ms = 80,
}) {
  img.Image? animation;
  for (final color in colors) {
    final frame = img.Image(width: width, height: height)..clear(color);
    img.fillRect(
      frame,
      x1: width ~/ 2,
      y1: 0,
      x2: width,
      y2: height,
      color: img.ColorRgb8(0, 0, 255),
    );
    frame.frameDuration = ms;
    if (animation == null) {
      animation = frame;
    } else {
      animation.addFrame(frame);
    }
  }
  return MemeImage(
    asset: MediaAsset.upload(
      img.GifEncoder(
        repeat: 0,
        quantizerType: img.QuantizerType.octree,
      ).encode(animation!),
      'gif',
    ),
    name: 'gif',
  );
}

final _red = img.ColorRgb8(255, 0, 0);
final _green = img.ColorRgb8(0, 255, 0);

MemeImage _loop() => MemeImage(
  asset: MediaAsset.upload(
    File('test/fixtures/meme_loop.mp4').readAsBytesSync(),
    'mp4',
  ),
  name: 'video',
);

void main() {
  late FakeMemeVideoEncoder encoder;
  final device = memeVideoEncoder;
  setUp(() => memeVideoEncoder = encoder = FakeMemeVideoEncoder());
  tearDown(() => memeVideoEncoder = device);

  test('videos keep their size, with even sides and within limits', () {
    (int, int) size(int width, int height) {
      final size = memeVideoSize(width, height);
      return (size.width, size.height);
    }

    expect(size(640, 360), (640, 360));
    expect(size(499, 281), (500, 282));
    expect(size(1080, 1080), (1080, 1080));
    expect(size(1920, 1080), (1080, 608));
    expect(size(1080, 1920), (608, 1080));
    // Too small for the encoder of Windows.
    expect(size(32, 16), (128, 64));
    // Extreme strips stay within the longest side.
    expect(size(2000, 20), (1080, 10));
  });

  testWidgets('every frame of a GIF keeps its time, with the texts', (
    tester,
  ) async {
    final file = (await tester.runAsync(
      () => renderMemeFile(
        template: _gif([_red, _green, _red]),
        boxes: const [
          MemeTextBox(
            left: 0,
            top: 0,
            right: 0.25,
            bottom: 1,
            whiteBackground: true,
          ),
        ],
      ),
    ))!;
    expect((file.extension, file.mimeType), ('mp4', 'video/mp4'));
    expect((file.frozen, file.noVideo), (false, false));
    expect(memeSavedText(file), 'Meme gespeichert.');
    final video = encoder.writers.single;
    expect((video.width, video.height), (120, 80));
    expect(video.finished, isTrue);
    expect(video.cancelled, isFalse);
    expect([for (final f in video.frames) f.time.inMilliseconds], [0, 80, 160]);
    expect([
      for (final f in video.frames) f.duration.inMilliseconds,
    ], everyElement(80));
    List<int> pixel(int frame, int x, int y) => video.frames[frame].rgba
        .sublist((y * 120 + x) * 4, (y * 120 + x) * 4 + 4);
    expect(pixel(0, 50, 40), [255, 0, 0, 255]);
    expect(pixel(1, 50, 40), [0, 255, 0, 255]);
    expect(pixel(2, 100, 40), [0, 0, 255, 255]);
  });

  testWidgets('the texts stand on every frame', (tester) async {
    await tester.runAsync(
      () => renderMemeFile(
        template: _gif([_red, _green]),
        boxes: const [
          MemeTextBox(
            left: 0,
            top: 0,
            right: 0.25,
            bottom: 1,
            whiteBackground: true,
          ),
        ],
        texts: const ['x'],
      ),
    );
    for (final frame in encoder.writers.single.frames) {
      // The corner of the white box.
      expect(frame.rgba.sublist(0, 4), [255, 255, 255, 255]);
    }
  });

  testWidgets('a cropped GIF gives a video of the part', (tester) async {
    await tester.runAsync(
      () => renderMemeFile(
        template: _gif([_red, _green], width: 400, height: 200),
        boxes: const [],
        crop: const MemeCrop(left: 0.5, top: 0, right: 1, bottom: 0.5),
      ),
    );
    final video = encoder.writers.single;
    expect((video.width, video.height), (200, 100));
    // Only the blue half is left.
    for (final frame in video.frames) {
      for (final at in [5, 100, 195]) {
        expect(
          frame.rgba.sublist((50 * 200 + at) * 4, (50 * 200 + at) * 4 + 4),
          [0, 0, 255, 255],
        );
      }
    }
  });

  testWidgets('a video template goes to the encoder as a whole', (
    tester,
  ) async {
    const crop = MemeCrop(left: 0, top: 0, right: 0.5, bottom: 1);
    final file = (await tester.runAsync(
      () => renderMemeFile(
        template: _loop(),
        boxes: MemeTextBox.classic,
        texts: const ['OBEN'],
        crop: crop,
      ),
    ))!;
    expect(file.extension, 'mp4');
    final plan = encoder.plans.single;
    expect(plan.crop, crop);
    expect((plan.width, plan.height), (64, 64));
    expect(plan.fps, 4);
    expect(plan.source.frameTimes, hasLength(4));
    // See-through except for the text.
    final alphas = [
      for (var i = 3; i < encoder.texts!.length; i += 4) encoder.texts![i],
    ];
    expect(alphas, contains(0));
    expect(alphas, contains(255));
  });

  testWidgets('GIF stays a choice', (tester) async {
    final file = (await tester.runAsync(
      () => renderMemeFile(
        template: _gif([_red, _green]),
        boxes: const [],
        motion: MemeMotion.gif,
      ),
    ))!;
    expect((file.extension, file.noVideo), ('gif', false));
    expect(img.decodeGif(file.bytes)!.numFrames, 2);
    expect(memeSavedText(file), 'Meme gespeichert.');
    expect(memeSharedNote(file), isNull);
    expect(encoder.writers, isEmpty);
  });

  for (final (why, broken) in [
    ('without an encoder', FakeMemeVideoEncoder(available: false)),
    ('when the encoder fails', FakeMemeVideoEncoder(fails: true)),
  ]) {
    testWidgets('$why a GIF is made, and said so', (tester) async {
      memeVideoEncoder = broken;
      final file = (await tester.runAsync(
        () => renderMemeFile(template: _gif([_red, _green]), boxes: const []),
      ))!;
      expect(file.extension, 'gif');
      expect((file.frozen, file.noVideo), (false, true));
      expect(memeSavedText(file), startsWith('Als GIF gespeichert.'));
      expect(memeSharedNote(file), startsWith('Als GIF geteilt.'));
      expect(broken.writers.every((writer) => writer.cancelled), isTrue);
    });
  }

  testWidgets('what does not move stays a picture', (tester) async {
    final still = (await tester.runAsync(
      () => renderMemeFile(template: _gif([_red]), boxes: const []),
    ))!;
    expect(
      (still.extension, still.frozen, still.noVideo),
      ('png', false, false),
    );
    expect(encoder.writers, isEmpty);
  });

  group('a party', () {
    late GameState game;

    Future<void> prepare(WidgetTester tester) async {
      final access = MemeLibraryAccess(MemeLibraryRepository.memory());
      MemeLibraryAccess.use(access);
      final template = _gif([_red, _green]);
      await tester.runAsync(
        () => access.update((library) {
          final (next, set) = library.createSet('s');
          return next.addToSet(set.id, [template]);
        }),
      );
      game = GameState(
        players: {'a': const Player(id: 'a', name: 'Anna')},
        meme: MemeState(
          sets: const [],
          templates: const {},
          history: [
            [
              MemeResult(
                authorId: 'a',
                entry: MemeEntry(imageId: template.id),
                boxes: MemeTextBox.classic,
              ),
            ],
          ],
        ),
      );
    }

    testWidgets('exports videos, or GIFs and counts them', (tester) async {
      await prepare(tester);
      var export = (await tester.runAsync(() => memePartyZip(game)))!;
      expect((export.count, export.noVideo), (1, 0));
      expect(
        ZipDecoder().decodeBytes(export.zip).files.single.name,
        'runde-01-platz-1-Anna.mp4',
      );
      memeVideoEncoder = FakeMemeVideoEncoder(available: false);
      export = (await tester.runAsync(() => memePartyZip(game)))!;
      expect((export.count, export.noVideo), (1, 1));
      expect(
        ZipDecoder().decodeBytes(export.zip).files.single.name,
        'runde-01-platz-1-Anna.gif',
      );
    });

    testWidgets('asks for the format, and not where there is no choice', (
      tester,
    ) async {
      MemeMotion? answer;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => answer = await askMemeMotion(context),
              child: const Text('ask'),
            ),
          ),
        ),
      );
      for (final (key, expected) in [
        ('meme-motion-mp4', MemeMotion.mp4),
        ('meme-motion-gif', MemeMotion.gif),
      ]) {
        await tester.tap(find.text('ask'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey(key)));
        await tester.pumpAndSettle();
        expect(answer, expected);
      }
      answer = null;
      memeVideoEncoder = FakeMemeVideoEncoder(available: false);
      await tester.tap(find.text('ask'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(answer, MemeMotion.mp4);
    });
  });

  group(
    'the encoder of Windows',
    () {
      setUp(() {
        videoFramesLibrary = Platform.environment['QUIZMO_MEDIA_DLL'];
        memeVideoEncoder = device;
      });
      tearDown(() => videoFramesLibrary = null);

      void check(Uint8List bytes, int width, int height, int frames) {
        final video = readMp4Video(bytes)!;
        expect((video.width, video.height), (width, height));
        expect(video.frameTimes, hasLength(frames));
        final text = String.fromCharCodes(bytes);
        expect(text.indexOf('moov'), lessThan(text.indexOf('mdat')));
        expect(text, isNot(contains('soun')));
      }

      testWidgets('writes animated pictures and videos', (tester) async {
        final gif = (await tester.runAsync(
          () => renderMemeFile(
            template: _gif([_red, _green, _red]),
            boxes: const [],
          ),
        ))!;
        expect(gif.extension, 'mp4');
        check(gif.bytes, 120, 80, 3);
        expect(readMp4Video(gif.bytes)!.frameTimes, [0, 80000, 160000]);
        // The result as a template of its own, only its blue half.
        final video = (await tester.runAsync(
          () => renderMemeFile(
            template: MemeImage(
              asset: MediaAsset.upload(gif.bytes, 'mp4'),
              name: 'video',
            ),
            boxes: const [],
            crop: const MemeCrop(left: 0.5, top: 0, right: 1, bottom: 1),
          ),
        ))!;
        expect(video.extension, 'mp4');
        // 60 x 80, enlarged to the shortest side of 64.
        check(video.bytes, 64, 86, 3);
      });
    },
    skip: Platform.environment['QUIZMO_MEDIA_DLL'] == null
        ? 'QUIZMO_MEDIA_DLL is not set'
        : null,
  );
}
