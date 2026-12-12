/// Memes as plain pictures (#116): template and texts in one PNG, every meme
/// of a party in one ZIP.
library;

import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/core/data/meme_library_repository.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/memes/meme_library_access.dart';
import 'package:quizmo/presentation/memes/meme_render.dart';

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
}
