/// Server-hosted meme sets: the import of a meme archive or folder into a
/// meme store directory (layout, JSON round trip, dedupe, resuming, catalog
/// merge, plain folders, broken input).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:quizmo/core/data/meme_archive.dart';
import 'package:quizmo/core/data/meme_store_writer.dart';
import 'package:quizmo/core/data/meme_store_writer_io.dart';
import 'package:quizmo/core/models/models.dart';

Uint8List _png(int shade) => Uint8List.fromList(
  img.encodePng(
    img.Image(width: 16, height: 8)..clear(img.ColorRgb8(shade, shade, shade)),
  ),
);

Uint8List _jpg(int shade) => Uint8List.fromList(
  img.encodeJpg(
    img.Image(width: 16, height: 8)..clear(img.ColorRgb8(shade, shade, shade)),
  ),
);

/// Enough of an MP4 for the signature check (`ftyp` box).
Uint8List _mp4(int seed) => Uint8List.fromList([
  0, 0, 0, 24, ...'ftypisom'.codeUnits, 0, 0, 2, 0, //
  ...'isomiso2'.codeUnits, seed, seed + 1,
]);

String _sha(List<int> bytes) => sha256.convert(bytes).toString();

const _box = MemeTextBox(
  left: 0.1,
  top: 0.1,
  right: 0.9,
  bottom: 0.3,
  hint: 'Top',
  style: MemeTextStyle.plainDark,
);

MemeImage _meme(int shade, {List<MemeTextBox> boxes = const []}) => MemeImage(
  asset: MediaAsset.upload(_png(shade), 'png'),
  name: 'meme$shade',
  boxes: boxes,
);

void main() {
  late Directory temp;
  late String out;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('meme-store-test');
    out = p.join(temp.path, 'store');
  });
  tearDown(() => temp.deleteSync(recursive: true));

  final tagged = _meme(10, boxes: const [_box]);
  final untagged = _meme(20);
  final shared = _meme(30);
  final video = MemeImage(
    asset: MediaAsset.upload(_mp4(1), 'mp4'),
    poster: MediaAsset.upload(_jpg(40), 'jpg'),
    name: 'loop',
    boxes: const [_box],
  );
  const classic = MemeSet(
    id: 'set-classic',
    versionId: 'v1',
    name: 'Classic',
    imageIds: [],
  );
  const animals = MemeSet(
    id: 'set-animals',
    versionId: 'v7',
    name: 'Animals',
    imageIds: [],
  );

  /// An archive from the app's own encoder: two sets sharing one picture.
  String archive({String name = 'public.quizmo-memes.zip'}) {
    var library = const MemeLibrary();
    for (final image in [tagged, untagged, shared, video]) {
      library = library.withImage(image);
    }
    final sets = [
      classic.copyWith(imageIds: [tagged.id, untagged.id, shared.id]),
      animals.copyWith(imageIds: [shared.id, video.id]),
    ];
    final path = p.join(temp.path, name);
    File(path).writeAsBytesSync(encodeMemeArchive(library, sets));
    return path;
  }

  Map<String, Object?> json(String relative) =>
      jsonDecode(File(p.join(out, relative)).readAsStringSync())
          as Map<String, Object?>;

  List<String> storedAssets() => [
    for (final entity in Directory(p.join(out, 'i')).listSync())
      p.basename(entity.path),
  ]..sort();

  test('writes the fixed layout from an archive of the app', () {
    final summary = importMemeStore(archive(), out);

    expect(summary.fromManifest, isTrue);
    expect(summary.sets.map((set) => set.id), ['set-animals', 'set-classic']);
    expect(summary.pictures, 5);
    expect(summary.assets, 5); // four templates and one poster
    expect(summary.filesWritten, 5);
    expect(summary.duplicates, 1); // the shared picture of the second set
    expect(summary.alreadyStored, 0);
    expect(summary.untagged, 3);
    expect(summary.skipped, isEmpty);
    expect(
      summary.bytesWritten,
      [
            tagged,
            untagged,
            shared,
            video,
          ].fold<int>(0, (sum, image) => sum + image.asset.bytes!.length) +
          video.poster!.bytes!.length,
    );

    // i/<sha256>: unchanged bytes, no extension, posters under their own id.
    expect(
      storedAssets(),
      [tagged.id, untagged.id, shared.id, video.id, video.poster!.id]..sort(),
    );
    for (final asset in [tagged.asset, video.asset, video.poster!]) {
      final bytes = File(p.join(out, 'i', asset.id)).readAsBytesSync();
      expect(bytes, asset.bytes);
      expect(_sha(bytes), asset.id);
    }

    expect(json('catalog.json'), {
      'version': 1,
      'sets': [
        {'id': 'set-animals', 'versionId': 'v7', 'name': 'Animals', 'count': 2},
        {'id': 'set-classic', 'versionId': 'v1', 'name': 'Classic', 'count': 3},
      ],
    });
    final set = json('sets/set-classic.json');
    expect(set.keys, ['id', 'versionId', 'name', 'images']);
    expect(set['versionId'], 'v1');
    expect(set['name'], 'Classic');
    expect(set['images'], [
      for (final image in [tagged, untagged, shared])
        image.toJson(includeData: false),
    ]);
    expect((json('sets/set-animals.json')['images']! as List).last, {
      'asset': {'id': video.id, 'mimeType': 'video/mp4'},
      'poster': {'id': video.poster!.id, 'mimeType': 'image/jpeg'},
      'name': 'loop',
      'boxes': [_box.toJson()],
    });
    // Nothing is left behind.
    expect(Directory(p.join(out, '.tmp')).existsSync(), isFalse);
    expect(Directory(out).listSync().map((e) => p.basename(e.path)).toSet(), {
      'catalog.json',
      'sets',
      'i',
    });
  });

  test('set files round-trip through MemeImage.fromJson', () {
    importMemeStore(archive(), out);

    final set = MemeStoreSet.fromJson(json('sets/set-animals.json'));
    expect(set.set.imageIds, [shared.id, video.id]);
    final loop = MemeImage.fromJson(
      (json('sets/set-animals.json')['images']! as List).last
          as Map<String, Object?>,
    );
    expect(loop.id, video.id);
    expect(loop.isVideo, isTrue);
    expect(loop.asset.data, isNull);
    expect(loop.poster!.id, video.poster!.id);
    expect(loop.poster!.data, isNull);
    expect(loop.name, 'loop');
    expect(loop.boxes, const [_box]);
    expect(loop.toJson(includeData: false), video.toJson(includeData: false));

    final plain = MemeStoreSet.fromJson(json('sets/set-classic.json')).images;
    expect(plain[1].boxes, isEmpty); // untagged: an empty list
    expect(plain[1].name, 'meme20');
    final catalog = MemeStoreCatalog.decode(
      File(p.join(out, 'catalog.json')).readAsStringSync(),
    );
    expect(catalog.sets.first.ref.versionId, 'v7');
  });

  test('toJson(includeData: false) round-trips for every template kind', () {
    for (final image in [tagged, untagged, video]) {
      final wire = jsonDecode(jsonEncode(image.toJson(includeData: false)));
      final back = MemeImage.fromJson(wire as Map<String, Object?>);
      expect(back.validationErrors, isEmpty);
      expect(back.toJson(includeData: false), image.toJson(includeData: false));
      expect(back.stillBytes, isNull);
    }
  });

  test('a second run writes no picture again (resumable)', () {
    final path = archive();
    importMemeStore(path, out);
    final file = File(p.join(out, 'i', tagged.id));
    final written = file.lastModifiedSync();
    // An interrupted run: one picture, the sets and the catalog are missing.
    File(p.join(out, 'i', untagged.id)).deleteSync();
    File(p.join(out, 'catalog.json')).deleteSync();
    Directory(p.join(out, 'sets')).deleteSync(recursive: true);
    Directory(p.join(out, '.tmp')).createSync();
    File(p.join(out, '.tmp', 'asset-0')).writeAsStringSync('left over');

    final summary = importMemeStore(path, out);

    expect(summary.filesWritten, 1);
    expect(summary.bytesWritten, untagged.asset.bytes!.length);
    expect(summary.alreadyStored, 4);
    expect(summary.duplicates, 1);
    expect(file.lastModifiedSync(), written);
    expect(storedAssets(), hasLength(5));
    expect((json('catalog.json')['sets']! as List), hasLength(2));
    expect(Directory(p.join(out, '.tmp')).existsSync(), isFalse);
  });

  test('a truncated stored picture is written again', () {
    final path = archive();
    importMemeStore(path, out);
    File(p.join(out, 'i', tagged.id)).writeAsBytesSync([1, 2, 3]);

    final summary = importMemeStore(path, out);

    expect(summary.filesWritten, 1);
    expect(
      File(p.join(out, 'i', tagged.id)).readAsBytesSync(),
      tagged.asset.bytes,
    );
  });

  test('merges into an existing catalog: same id replaces, others stay', () {
    importMemeStore(archive(), out);
    // A newer export of one set (a picture less, new version), plus a new set.
    final library = const MemeLibrary().withImage(tagged).withImage(untagged);
    final second = p.join(temp.path, 'second.quizmo-memes.zip');
    File(second).writeAsBytesSync(
      encodeMemeArchive(library, [
        classic.copyWith(versionId: 'v2', imageIds: [tagged.id]),
        MemeSet(
          id: 'set-new',
          versionId: 'n1',
          name: 'New',
          imageIds: [untagged.id],
        ),
      ]),
    );

    final summary = importMemeStore(second, out);

    expect(summary.filesWritten, 0);
    expect(summary.alreadyStored, 2);
    expect(json('catalog.json')['sets'], [
      {'id': 'set-animals', 'versionId': 'v7', 'name': 'Animals', 'count': 2},
      {'id': 'set-classic', 'versionId': 'v2', 'name': 'Classic', 'count': 1},
      {'id': 'set-new', 'versionId': 'n1', 'name': 'New', 'count': 1},
    ]);
    expect((json('sets/set-classic.json')['images']! as List), hasLength(1));
    expect(File(p.join(out, 'sets', 'set-animals.json')).existsSync(), isTrue);
  });

  test('a dry run checks everything and writes nothing', () {
    final summary = importMemeStore(archive(), out, dryRun: true);

    expect(summary.dryRun, isTrue);
    expect(summary.pictures, 5);
    expect(summary.filesWritten, 5);
    expect(summary.duplicates, 1);
    expect(Directory(out).existsSync(), isFalse);
  });

  test('an extracted archive folder gives the same store', () {
    importMemeStore(archive(), out);
    final folder = p.join(temp.path, 'extracted');
    final zip = ZipDecoder().decodeBytes(
      File(p.join(temp.path, 'public.quizmo-memes.zip')).readAsBytesSync(),
    );
    for (final file in zip.files) {
      File(p.join(folder, file.name))
        ..createSync(recursive: true)
        ..writeAsBytesSync(file.readBytes()!);
    }
    final other = p.join(temp.path, 'store2');

    final summary = importMemeStore(folder, other);

    expect(summary.fromManifest, isTrue);
    expect(summary.filesWritten, 5);
    for (final file in [
      'catalog.json',
      'sets/set-classic.json',
      'sets/set-animals.json',
    ]) {
      expect(
        File(p.join(other, file)).readAsStringSync(),
        File(p.join(out, file)).readAsStringSync(),
      );
    }
    expect(
      Directory(p.join(other, 'i'))
          .listSync()
          .map((e) => p.basename(e.path))
          .toList()
        ..sort(),
      storedAssets(),
    );
  });

  group('plain folders', () {
    String folder() {
      final root = p.join(temp.path, 'party');
      void put(String name, List<int> bytes) => File(p.join(root, name))
        ..createSync(recursive: true)
        ..writeAsBytesSync(bytes);
      put('cats/a.png', _png(50));
      put(
        'cats/a.json',
        utf8.encode(
          jsonEncode({
            'boxes': [_box.toJson()],
          }),
        ),
      );
      put('cats/copy-of-a.png', _png(50));
      put('cats/b.jpg', _jpg(60));
      put('cats/loop.mp4', _mp4(5));
      put('cats/loop.poster.jpg', _jpg(70));
      put('cats/notes.txt', utf8.encode('no picture'));
      put('cats/fake.png', utf8.encode('not a png'));
      put('cats/.hidden.png', _png(51));
      put('root.png', _png(80));
      put(
        'quizmo-meme-boxes.json',
        utf8.encode(
          jsonEncode({
            'kind': 'quizmo-meme-boxes',
            'version': 1,
            'images': [
              {
                'file': 'root.png',
                'boxes': [_box.toJson()],
              },
            ],
          }),
        ),
      );
      return root;
    }

    test('every folder is a set; boxes, posters, duplicates, skips', () {
      final summary = importMemeStore(folder(), out);

      expect(summary.fromManifest, isFalse);
      expect(summary.sets.map((set) => '${set.name}:${set.count}'), [
        'cats:3',
        'party:1',
      ]);
      expect(summary.pictures, 4);
      expect(summary.duplicates, 1);
      expect(summary.untagged, 2);
      expect(summary.skipped, hasLength(2));
      expect(summary.skipped.join('\n'), contains('cats/notes.txt'));
      expect(summary.skipped.join('\n'), contains('cats/fake.png'));
      expect(storedAssets(), hasLength(5)); // a, b, loop, its poster, root

      final cats = MemeStoreSet.fromJson(
        json('sets/${summary.sets.first.id}.json'),
      );
      expect(cats.images.map((image) => image.name), ['a', 'b', 'loop']);
      expect(cats.images[0].id, _sha(_png(50)));
      expect(cats.images[0].boxes, const [_box]);
      expect(cats.images[1].boxes, isEmpty);
      expect(cats.images[2].poster!.id, _sha(_jpg(70)));
      expect(cats.set.validationErrors, isEmpty);
      final root = MemeStoreSet.fromJson(
        json('sets/${summary.sets.last.id}.json'),
      );
      expect(root.images.single.boxes, const [_box]);
    });

    test('importing the folder again keeps ids; a new picture changes '
        'the version only', () {
      final root = folder();
      final first = importMemeStore(root, out);
      final again = importMemeStore(root, out);

      expect(again.filesWritten, 0);
      expect(again.sets.map((set) => set.id), first.sets.map((set) => set.id));
      expect(
        again.sets.map((set) => set.versionId),
        first.sets.map((set) => set.versionId),
      );
      expect((json('catalog.json')['sets']! as List), hasLength(2));

      File(p.join(root, 'cats', 'c.png')).writeAsBytesSync(_png(90));
      final grown = importMemeStore(root, out);

      expect(grown.filesWritten, 1);
      expect(grown.sets.first.id, first.sets.first.id);
      expect(grown.sets.first.versionId, isNot(first.sets.first.versionId));
      expect(grown.sets.first.count, 4);
      expect(grown.sets.last.versionId, first.sets.last.versionId);
      expect((json('catalog.json')['sets']! as List), hasLength(2));
    });

    test('a ZIP of plain folders works like the folder', () {
      final root = folder();
      final zip = Archive();
      for (final file in Directory(root).listSync(recursive: true)) {
        if (file is! File) continue;
        zip.addFile(
          ArchiveFile.bytes(
            p.relative(file.path, from: root).replaceAll(r'\', '/'),
            file.readAsBytesSync(),
          ),
        );
      }
      final path = p.join(temp.path, 'party.zip');
      File(path).writeAsBytesSync(ZipEncoder().encode(zip));

      final summary = importMemeStore(path, out);
      final other = p.join(temp.path, 'store2');
      final fromFolder = importMemeStore(root, other);

      expect(summary.pictures, 4);
      expect(
        File(p.join(out, 'catalog.json')).readAsStringSync(),
        File(p.join(other, 'catalog.json')).readAsStringSync(),
      );
      expect(summary.skipped, fromFolder.skipped);
    });
  });

  group('broken input stops the import and keeps the catalog', () {
    /// The archive with [change] applied to its entries.
    String broken(void Function(Map<String, List<int>> files) change) {
      final zip = ZipDecoder().decodeBytes(File(archive()).readAsBytesSync());
      final files = {
        for (final file in zip.files) file.name: file.readBytes()!.toList(),
      };
      change(files);
      final result = Archive();
      files.forEach(
        (name, bytes) => result.addFile(ArchiveFile.bytes(name, bytes)),
      );
      final path = p.join(temp.path, 'broken.quizmo-memes.zip');
      File(path).writeAsBytesSync(ZipEncoder().encode(result));
      return path;
    }

    void expectRefused(String path, String message) {
      importMemeStore(archive(name: 'good.quizmo-memes.zip'), out);
      final catalog = File(p.join(out, 'catalog.json')).readAsStringSync();
      expect(
        () => importMemeStore(path, out),
        throwsA(
          isA<MemeStoreException>().having(
            (e) => e.message,
            'message',
            contains(message),
          ),
        ),
      );
      expect(File(p.join(out, 'catalog.json')).readAsStringSync(), catalog);
      expect(Directory(p.join(out, '.tmp')).existsSync(), isFalse);
    }

    test('no ZIP at all', () {
      final path = p.join(temp.path, 'noise.zip');
      File(path).writeAsBytesSync(List.filled(4000, 7));
      expectRefused(path, 'not a valid ZIP');
    });

    test('a cut off ZIP', () {
      final bytes = File(archive()).readAsBytesSync();
      final path = p.join(temp.path, 'cut.zip');
      File(path).writeAsBytesSync(bytes.sublist(0, bytes.length ~/ 2));
      expectRefused(path, 'not a valid ZIP');
    });

    test('a picture with other content than its id', () {
      expectRefused(
        broken((files) => files['Classic/meme10.png'] = _png(11)),
        'Classic/meme10.png',
      );
    });

    test('a missing picture', () {
      expectRefused(
        broken((files) => files.remove('Classic/meme20.png')),
        'missing',
      );
    });

    test('a damaged set.json, manifest or sidecar', () {
      expectRefused(
        broken((files) => files['Classic/set.json'] = utf8.encode('{')),
        'Classic/',
      );
      expectRefused(
        broken((files) => files['manifest.json'] = utf8.encode('[]')),
        'manifest.json',
      );
      expectRefused(
        broken(
          (files) => files['Classic/meme10.json'] = utf8.encode(
            jsonEncode({
              'boxes': [
                {'left': 0.5, 'top': 0, 'right': 0.4, 'bottom': 1},
              ],
            }),
          ),
        ),
        'Classic/',
      );
    });

    test('an archive of a newer Quizmo', () {
      expectRefused(
        broken(
          (files) => files['manifest.json'] = utf8.encode(
            jsonEncode({
              'schemaVersion': Quiz.currentSchemaVersion + 1,
              'kind': memeArchiveKind,
              'sets': <Object>[],
            }),
          ),
        ),
        'Update Quizmo',
      );
    });

    test('nothing to import, a missing input, a broken catalog', () {
      final empty = Directory(p.join(temp.path, 'empty'))..createSync();
      expectRefused(empty.path, 'No meme templates');
      expectRefused(p.join(temp.path, 'nowhere.zip'), 'does not exist');

      File(p.join(out, 'catalog.json')).writeAsStringSync('{"version":2}');
      expect(
        () => importMemeStore(archive(), out),
        throwsA(isA<MemeStoreException>()),
      );
      expect(
        File(p.join(out, 'catalog.json')).readAsStringSync(),
        '{"version":2}',
      );
    });

    test('files of an archive outside its sets are listed, not imported', () {
      final summary = importMemeStore(
        broken((files) => files['Classic/extra.png'] = _png(99)),
        out,
      );
      expect(summary.skipped.single, contains('Classic/extra.png'));
      expect(storedAssets(), isNot(contains(_sha(_png(99)))));
    });
  });

  test('catalog merge keeps the order and replaces by id', () {
    const a = MemeStoreCatalogEntry(
      id: 'a',
      versionId: '1',
      name: 'A',
      count: 1,
    );
    const b = MemeStoreCatalogEntry(
      id: 'b',
      versionId: '1',
      name: 'B',
      count: 2,
    );
    const b2 = MemeStoreCatalogEntry(
      id: 'b',
      versionId: '2',
      name: 'B',
      count: 3,
    );
    const c = MemeStoreCatalogEntry(
      id: 'c',
      versionId: '1',
      name: 'C',
      count: 4,
    );
    final merged = const MemeStoreCatalog(sets: [a, b]).merged([c, b2]);
    expect(merged.sets.map((e) => '${e.id}${e.versionId}'), ['a1', 'b2', 'c1']);
    expect(MemeStoreCatalog.decode(merged.encode()).sets.map((e) => e.count), [
      1,
      3,
      4,
    ]);
  });

  test('paths and file kinds of the layout', () {
    expect(memeStoreSetPath('abc'), 'sets/abc.json');
    expect(memeStoreAssetPath('ff'), 'i/ff');
    expect(memeStoreMimeType('a/b.JPEG'), 'image/jpeg');
    expect(memeStoreMimeType('a/b.svg'), isNull);
    expect(memeStoreEntryName(r'\a\b.png'), 'a/b.png');
    expect(memeStoreEntryName('__MACOSX/a.png'), isNull);
    expect(memeStoreFallbackName('Public.quizmo-memes.zip'), 'Public');
    expect(memeStoreFallbackName('x.zip'), 'x');
    expect(
      memeStoreSignatureMatches('image/gif', 'GIF89a..'.codeUnits),
      isTrue,
    );
    expect(memeStoreSignatureMatches('image/webp', 'RIFF'.codeUnits), isFalse);
  });
}
