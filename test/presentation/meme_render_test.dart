/// Memes as plain pictures (#116): template and texts in one PNG, every meme
/// of a party in one ZIP.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/core/crypto/media_vault.dart';
import 'package:quizmo/core/data/meme_library_repository.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/meme_server_store.dart';
import 'package:quizmo/presentation/memes/meme_library_access.dart';
import 'package:quizmo/presentation/memes/meme_render.dart';
import 'package:quizmo/presentation/memes/meme_server_access.dart';

/// A server's meme store holding [pictures]; records what is asked for.
class _Store implements MemeServerStore {
  _Store(Iterable<MemeImage> pictures)
    : _pictures = {for (final image in pictures) image.id: image.asset.bytes!};

  final Map<String, Uint8List> _pictures;
  final requested = <String>[];

  @override
  Future<Uint8List> asset(String assetId) async {
    requested.add(assetId);
    return _pictures[assetId] ??
        (throw const MemeServerException('404', statusCode: 404));
  }

  @override
  Future<BlockGrant?> grantOf(MediaAsset asset, Uri server) async => null;

  @override
  Uint8List? cachedAsset(String assetId) => null;

  @override
  Future<List<MemeServerSetInfo>> catalog() async => const [];

  @override
  Future<MemeServerSet> loadSet(String setId) =>
      throw const MemeServerException('404', statusCode: 404);
}

MemeImage _template(int width, int height) => MemeImage(
  asset: MediaAsset.upload(
    Uint8List.fromList(
      img.encodePng(
        img.Image(width: width, height: height)
          ..clear(img.ColorRgb8(30, 90, 30)),
      ),
    ),
    'png',
  ),
  name: 'green',
);

/// How many pixels of [png] differ from the template's green.
int _changed(Uint8List png) {
  final image = img.decodePng(png)!;
  var count = 0;
  for (final pixel in image) {
    if ((pixel.r - 30).abs() > 8 ||
        (pixel.g - 90).abs() > 8 ||
        (pixel.b - 30).abs() > 8) {
      count++;
    }
  }
  return count;
}

/// An animated WebP of plain [colors], each frame shown [ms] milliseconds.
/// package:image writes still ones only, so the container is built here.
Uint8List _animatedWebp(List<img.Color> colors, int ms) {
  List<int> u24(int value) => [
    value & 255,
    (value >> 8) & 255,
    (value >> 16) & 255,
  ];
  List<int> u32(int value) => [...u24(value), (value >> 24) & 255];
  List<int> chunk(String name, List<int> data) => [
    ...name.codeUnits,
    ...u32(data.length),
    ...data,
    if (data.length.isOdd) 0,
  ];
  final body = [
    ...'WEBP'.codeUnits,
    // Animation flag, canvas 40 x 20.
    ...chunk('VP8X', [2, 0, 0, 0, ...u24(39), ...u24(19)]),
    ...chunk('ANIM', [0, 0, 0, 0, 0, 0]),
    for (final color in colors)
      ...chunk('ANMF', [
        ...u24(0),
        ...u24(0),
        ...u24(39),
        ...u24(19),
        ...u24(ms),
        2, // no blending
        // The picture chunk of a still WebP, without its RIFF header.
        ...img
            .encodeWebP(img.Image(width: 40, height: 20)..clear(color))
            .skip(12),
      ]),
  ];
  return Uint8List.fromList([
    ...'RIFF'.codeUnits,
    ...u32(body.length),
    ...body,
  ]);
}

void main() {
  testWidgets('a meme becomes one picture in the template\'s size', (
    tester,
  ) async {
    final template = _template(400, 300);
    final (plain, captioned, white) = (await tester.runAsync(
      () async => (
        await renderMemePng(template: template, boxes: MemeTextBox.classic),
        await renderMemePng(
          template: template,
          boxes: MemeTextBox.classic,
          texts: const ['OBEN', 'UNTEN'],
        ),
        await renderMemePng(
          template: template,
          boxes: const [],
          extras: const [
            MemeExtraText(
              box: MemeTextBox(
                left: 0.1,
                top: 0.4,
                right: 0.6,
                bottom: 0.6,
                whiteBackground: true,
                style: MemeTextStyle.plainDark,
              ),
              text: 'Hallo',
            ),
          ],
        ),
      ),
    ))!;
    final decoded = img.decodePng(captioned)!;
    expect((decoded.width, decoded.height), (400, 300));
    expect(_changed(plain), 0);
    expect(_changed(captioned), greaterThan(500));
    // The white box covers its whole area (about 200 × 60 pixels).
    expect(_changed(white), greaterThan(200 * 60 * 0.9));
  });

  testWidgets('large templates are scaled down', (tester) async {
    final png = await tester.runAsync(
      () => renderMemePng(
        template: _template(3000, 1000),
        boxes: MemeTextBox.classic,
        texts: const ['x'],
      ),
    );
    final decoded = img.decodePng(png!)!;
    expect((decoded.width, decoded.height), (memeRenderMaxSide, 683));
  });

  test('file names are readable and safe', () {
    expect(
      memeResultFileName(3, 1, 'Anna / Ben?'),
      'runde-03-platz-1-Anna-Ben.png',
    );
    expect(memeFileStem('  '), 'meme');
    expect(memeFileStem('Zoë 😀'), 'Zoë');
  });

  testWidgets('every meme of the party goes into one ZIP', (tester) async {
    final access = MemeLibraryAccess(MemeLibraryRepository.memory());
    MemeLibraryAccess.use(access);
    final template = _template(200, 100);
    final missing = _template(201, 100);
    await tester.runAsync(
      () => access.update((library) {
        final (next, set) = library.createSet('s');
        return next.addToSet(set.id, [template]);
      }),
    );
    MemeResult result(String author, String imageId) => MemeResult(
      authorId: author,
      entry: MemeEntry(imageId: imageId, texts: const ['hi']),
      boxes: MemeTextBox.classic,
    );
    final game = GameState(
      players: {
        'a': const Player(id: 'a', name: 'Anna'),
        'b': const Player(id: 'b', name: 'Ben'),
      },
      meme: MemeState(
        sets: const [],
        templates: const {},
        history: [
          [result('a', template.id), result('b', missing.id)],
          [result('b', template.id)],
        ],
      ),
    );
    final export = (await tester.runAsync(() => memePartyZip(game)))!;
    expect(export.count, 2);
    expect(export.missing, 1);
    final archive = ZipDecoder().decodeBytes(export.zip);
    expect(archive.files.map((file) => file.name), [
      'runde-01-platz-1-Anna.png',
      'runde-02-platz-1-Ben.png',
    ]);
  });

  testWidgets('an animated GIF template exports an animated GIF (#147)', (
    tester,
  ) async {
    final first = img.Image(width: 120, height: 60)
      ..clear(img.ColorRgb8(30, 90, 30))
      ..frameDuration = 100;
    first.addFrame(
      img.Image(width: 120, height: 60)
        ..clear(img.ColorRgb8(90, 30, 30))
        ..frameDuration = 100,
    );
    final gif = MemeImage(
      asset: MediaAsset.upload(img.encodeGif(first), 'gif'),
      name: 'gif',
    );
    final file = (await tester.runAsync(
      () => renderMemeFile(
        template: gif,
        boxes: MemeTextBox.classic,
        texts: const ['OBEN', 'UNTEN'],
      ),
    ))!;
    expect(file.extension, 'gif');
    expect(file.mimeType, 'image/gif');
    final decoded = img.decodeGif(file.bytes)!;
    expect(decoded.numFrames, 2);
    // The texts are on every frame: more than the two flat colours.
    for (final frame in decoded.frames) {
      final colours = <int>{
        for (final pixel in frame)
          (pixel.r.toInt() << 16) | (pixel.g.toInt() << 8) | pixel.b.toInt(),
      };
      expect(colours.length, greaterThan(2));
    }
    // A still template stays a PNG; so does a video in an app.
    final still = (await tester.runAsync(
      () => renderMemeFile(
        template: _template(80, 40),
        boxes: MemeTextBox.classic,
      ),
    ))!;
    expect(still.extension, 'png');
  });

  testWidgets('an animated WebP template exports an animated GIF (#217)', (
    tester,
  ) async {
    final file = (await tester.runAsync(
      () => renderMemeFile(
        template: MemeImage(
          asset: MediaAsset.upload(
            _animatedWebp([
              img.ColorRgb8(200, 0, 0),
              img.ColorRgb8(0, 0, 200),
              img.ColorRgb8(0, 160, 0),
            ], 120),
            'webp',
          ),
          name: 'webp',
        ),
        boxes: const [],
      ),
    ))!;
    expect(file.extension, 'gif');
    expect(file.frozen, isFalse);
    final gif = img.decodeGif(file.bytes)!;
    expect(gif.numFrames, 3);
    expect([for (final f in gif.frames) f.frameDuration], everyElement(120));
    expect(gif.frames[0].getPixel(20, 10).r, greaterThan(150));
    expect(gif.frames[1].getPixel(20, 10).b, greaterThan(150));
    expect(gif.frames[2].getPixel(20, 10).g, greaterThan(120));
  });

  testWidgets('a moving template saved as a still says so (#217)', (
    tester,
  ) async {
    // The test process has no native frame reader.
    final video = File('test/fixtures/meme_loop.mp4').readAsBytesSync();
    final file = (await tester.runAsync(
      () => renderMemeFile(
        template: MemeImage(
          asset: MediaAsset.upload(video, 'mp4'),
          name: 'video',
        ),
        boxes: const [],
      ),
    ))!;
    expect(file.extension, 'png');
    expect(file.frozen, isTrue);
    expect(memeSavedText(file), contains('Standbild'));
    final still = (await tester.runAsync(
      () => renderMemeFile(template: _template(40, 20), boxes: const []),
    ))!;
    expect(still.frozen, isFalse);
    expect(memeSavedText(still), 'Meme gespeichert.');
  });

  testWidgets('a meme of a server set is drawn with the picture loaded by id', (
    tester,
  ) async {
    // This device holds no set; the party plays one from the server.
    MemeLibraryAccess.use(MemeLibraryAccess(MemeLibraryRepository.memory()));
    final template = _template(200, 100);
    final store = _Store([template]);
    MemeServerAccess.use(MemeServerAccess(store));
    addTearDown(() => MemeServerAccess.use(MemeServerAccess(null)));
    final meme = MemeState.start(
      const MemeFormat(
        sets: [MemeSetRef(id: 'big', versionId: 'v', name: 'Kiste')],
      ),
      [template],
      serverSets: const [MemeSetRef(id: 'big', versionId: 'v', name: 'Kiste')],
    );
    final result = MemeResult(
      authorId: 'a',
      entry: MemeEntry(imageId: template.id, texts: const ['OBEN']),
      boxes: MemeTextBox.classic,
    );
    final png = (await tester.runAsync(() => renderMemeResult(result, meme)))!;
    final decoded = img.decodePng(png)!;
    expect((decoded.width, decoded.height), (200, 100));
    expect(_changed(png), greaterThan(0));
    expect(store.requested, [template.id]);

    // The same template in a party of local sets is simply missing here,
    // and the server is not asked.
    final local = await tester.runAsync(
      () => renderMemeResult(result, meme.copyWith(serverSetIds: const {})),
    );
    expect(local, isNull);
    expect(store.requested, [template.id]);
    // A picture the server does not have is missing, not an error.
    final gone = await tester.runAsync(
      () => renderMemeResult(
        MemeResult(
          authorId: 'a',
          entry: MemeEntry(imageId: _template(202, 100).id),
        ),
        meme,
      ),
    );
    expect(gone, isNull);
  });
}
