/// The AI meme tagging guide (#116) and its box file: every example of both
/// guides reads cleanly, box files apply by file name, and a box file in a
/// folder or ZIP is read along with the pictures.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/core/data/meme_archive.dart';
import 'package:quizmo/core/data/meme_box_suggestions.dart';
import 'package:quizmo/core/models/models.dart';

Uint8List _png(int width) =>
    Uint8List.fromList(img.encodePng(img.Image(width: width, height: 40)));

void main() {
  for (final path in ['docs/ai-meme-guide.md', 'docs/ai-meme-guide.en.md']) {
    test('$path: every example is a valid box file', () {
      final guide = File(path).readAsStringSync();
      expect(guide, contains('**$memeBoxFileVersion**'));
      final examples = RegExp(
        r'```json quizmo-meme-boxes\r?\n([\s\S]*?)\r?\n```',
      ).allMatches(guide).map((match) => match.group(1)!).toList();
      expect(examples, hasLength(3));
      final names = <String>{};
      for (final example in examples) {
        names.addAll(parseMemeBoxFile(example).keys);
      }
      expect(names, contains('you-guys-are-getting-paid'));
      // The grid example has one box below every one of the four people.
      final grid = parseMemeBoxFile(examples[1])['you-guys-are-getting-paid']!;
      expect(grid, hasLength(4));
    });

    test('$path ships with the app', () {
      expect(File('pubspec.yaml').readAsStringSync(), contains('- $path'));
    });
  }

  test('broken and newer box files are refused', () {
    expect(() => parseMemeBoxFile('{'), throwsA(isA<MemeBoxFileException>()));
    expect(
      () => parseMemeBoxFile(jsonEncode({'kind': 'other', 'version': 1})),
      throwsA(isA<MemeBoxFileException>()),
    );
    expect(
      () => parseMemeBoxFile(
        jsonEncode({'kind': memeBoxFileKind, 'version': 2, 'images': []}),
      ),
      throwsA(isA<MemeBoxFileException>()),
    );
    expect(
      () => parseMemeBoxFile(
        jsonEncode({
          'kind': memeBoxFileKind,
          'version': 1,
          'images': [
            {
              'file': 'a.png',
              'boxes': [
                {'left': 0.6, 'top': 0, 'right': 0.4, 'bottom': 1},
              ],
            },
          ],
        }),
      ),
      throwsA(isA<MemeBoxFileException>()),
    );
  });

  String boxFile(Map<String, List<MemeTextBox>> boxes) => jsonEncode({
    'kind': memeBoxFileKind,
    'version': 1,
    'images': [
      for (final entry in boxes.entries)
        {
          'file': entry.key,
          'boxes': [for (final box in entry.value) box.toJson()],
        },
    ],
  });

  const box = MemeTextBox(left: 0.1, top: 0.6, right: 0.9, bottom: 0.8);

  test('a box file applies by name, keeping tagged pictures unless asked', () {
    final tagged = MemeImage(
      asset: MediaAsset.upload(_png(20), 'png'),
      name: 'Tagged',
      boxes: const [MemeTextBox(left: 0, top: 0, right: 1, bottom: 0.2)],
    );
    final plain = MemeImage(
      asset: MediaAsset.upload(_png(30), 'png'),
      name: 'plain',
    );
    var (library, set) = const MemeLibrary().createSet('s');
    library = library.addToSet(set.id, [tagged, plain]);
    final version = library.sets[set.id]!.versionId;
    final boxes = parseMemeBoxFile(
      boxFile({
        'plain.jpg': [box],
        'TAGGED.png': [box],
        'missing.png': [box],
      }),
    );
    final result = applyMemeBoxSuggestions(library, set.id, boxes);
    expect(result.applied, 1);
    expect(result.unmatched, ['missing']);
    expect(result.library.images[plain.id]!.boxes, [box]);
    expect(result.library.images[tagged.id]!.boxes, tagged.boxes);
    expect(result.library.sets[set.id]!.versionId, version);
    final all = applyMemeBoxSuggestions(
      library,
      set.id,
      boxes,
      overwrite: true,
    );
    expect(all.applied, 2);
  });

  test('a box file in the folder tags the pictures on import', () {
    final archive = memeSetsFromFiles(
      {
        'classic/drake.png': _png(20),
        'classic/other.png': _png(30),
        'classic/$memeBoxFileName': utf8.encode(
          boxFile({
            'drake.jpg': [box],
          }),
        ),
        memeBoxFileName: utf8.encode(
          boxFile({
            'other.png': [box, box],
          }),
        ),
      }.map((key, value) => MapEntry(key, Uint8List.fromList(value))),
      fallbackName: 'x',
    );
    final images = archive.sets.single.images;
    expect(images.firstWhere((i) => i.name == 'drake').boxes, [box]);
    expect(images.firstWhere((i) => i.name == 'other').boxes, hasLength(2));
    expect(archive.skipped, isEmpty);
  });
}
