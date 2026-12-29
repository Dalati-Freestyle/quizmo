/// Fixed meme sets of a server: the import of a meme archive or folder into
/// encrypted blocks (#228): layout, dedupe, resuming, catalog merge, key file,
/// plain folders, broken input; and that nothing readable is left.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:quizmo/core/crypto/library_key.dart';
import 'package:quizmo/core/crypto/media_vault.dart';
import 'package:quizmo/core/data/meme_archive.dart';
import 'package:quizmo/core/data/meme_store_writer.dart';
import 'package:quizmo/core/data/meme_store_writer_io.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/common/qr_picture.dart';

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

  final key = LibraryKey.random();
  var clock = DateTime.utc(2026, 12, 29);

  Future<MemeStoreImportSummary> import(
    String path, {
    String? to,
    LibraryKey? with_,
    bool dryRun = false,
    bool replaceAll = false,
    bool prune = false,
  }) => importMemeStore(
    path,
    to ?? out,
    key: with_ ?? key,
    dryRun: dryRun,
    replaceAll: replaceAll,
    prune: prune,
    now: () => clock,
  );

  Future<Uint8List> open(String block, [String? store]) async =>
      key.open(block, File(p.join(store ?? out, block)).readAsBytesSync());

  Future<MemeStoreCatalog> catalog([String? store]) async =>
      MemeStoreCatalog.decode(
        utf8.decode(await open(await key.catalogBlock(), store)),
      );

  Future<MemeStoreSet> storedSet(String id, [String? store]) async {
    final entry = (await catalog(store)).sets.firstWhere((s) => s.id == id);
    final bytes = await open(await key.setBlock(entry.hash), store);
    expect(_sha(bytes), entry.hash);
    return MemeStoreSet.fromJson(jsonDecode(utf8.decode(bytes)) as JsonMap);
  }

  Future<File> fileOf(MediaAsset asset) async =>
      File(p.join(out, (await key.grantFor(asset.id, asset.mimeType)).blockId));

  List<String> names([String? store]) => [
    for (final entity in Directory(store ?? out).listSync())
      p.basename(entity.path),
  ]..sort();

  List<String> lines(MemeStoreCatalog catalog) => [
    for (final set in catalog.sets)
      '${set.id} ${set.versionId} ${set.name} ${set.count}',
  ];

  test('writes nothing but blocks that only the key opens', () async {
    final summary = await import(archive());

    expect(summary.fromManifest, isTrue);
    expect(summary.sets.map((set) => set.id), ['set-animals', 'set-classic']);
    expect(summary.pictures, 5);
    expect(summary.assets, 5); // four templates and one poster
    expect(summary.filesWritten, 5);
    expect(summary.duplicates, 1); // the shared picture of the second set
    expect(summary.alreadyStored, 0);
    expect(summary.untagged, 3);
    expect(summary.skipped, isEmpty);
    expect(summary.unused, 0);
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

    // One flat folder: five media, two sets, the catalog.
    expect(names(), hasLength(8));
    expect(names().every(isBlockId), isTrue);
    for (final image in [tagged, untagged, shared, video]) {
      for (final asset in [image.asset, ?image.poster]) {
        final block = (await fileOf(asset)).readAsBytesSync();
        final grant = await key.grantFor(asset.id, asset.mimeType);
        expect(await grant.open(block), asset.bytes);
      }
    }
    expect(lines(await catalog()), [
      'set-animals v7 Animals 2',
      'set-classic v1 Classic 3',
    ]);
    final set = await storedSet('set-classic');
    expect(set.toJson()['images'], [
      for (final image in [tagged, untagged, shared])
        image.toJson(includeData: false),
    ]);
    final loop = (await storedSet('set-animals')).images.last;
    expect(loop.toJson(includeData: false), video.toJson(includeData: false));
    expect(loop.asset.data, isNull);
  });

  test('neither names nor content tell what is in there', () async {
    await import(archive());
    final secrets = [
      for (final text in [
        'Classic', 'Animals', 'set-classic', 'meme10', 'loop', 'Top', //
        'versionId', 'ftypisom', key.text, key.text.split('|').last,
        for (final image in [tagged, video])
          for (final asset in [image.asset, ?image.poster]) asset.id,
      ])
        text.codeUnits,
      tagged.asset.bytes!.sublist(0, 24),
      _jpg(40).sublist(0, 20),
    ];
    for (final name in names()) {
      final bytes = File(p.join(out, name)).readAsBytesSync();
      final content = latin1.decode(bytes);
      for (final secret in secrets) {
        final text = String.fromCharCodes(secret);
        expect(name.contains(text) || content.contains(text), isFalse);
      }
      // No size tells which picture it is.
      expect([
        for (final image in [tagged, untagged, shared, video])
          image.asset.bytes!.length,
      ], isNot(contains(bytes.length)));
    }
    // Another key finds none of it.
    final other = LibraryKey.random();
    expect(names(), isNot(contains(await other.catalogBlock())));
    expect(
      names(),
      isNot(contains((await other.grantFor(tagged.id, '')).blockId)),
    );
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

  test('a second run writes no picture again (resumable)', () async {
    final path = archive();
    await import(path);
    final file = await fileOf(tagged.asset);
    final written = file.lastModifiedSync();
    // An interrupted run: one picture and the catalog are missing.
    (await fileOf(untagged.asset)).deleteSync();
    File(p.join(out, await key.catalogBlock())).deleteSync();
    File(p.join(out, 'x.pending')).writeAsStringSync('left over');

    final summary = await import(path);

    expect(summary.filesWritten, 1);
    expect(summary.bytesWritten, untagged.asset.bytes!.length);
    expect(summary.alreadyStored, 4);
    expect(summary.duplicates, 1);
    expect(file.lastModifiedSync(), written);
    expect(names(), hasLength(8));
    expect(names().every(isBlockId), isTrue);
    expect((await catalog()).sets, hasLength(2));
  });

  test('a truncated stored picture is written again', () async {
    final path = archive();
    await import(path);
    (await fileOf(tagged.asset)).writeAsBytesSync([1, 2, 3]);

    final summary = await import(path);

    expect(summary.filesWritten, 1);
    final grant = await key.grantFor(tagged.id, 'image/png');
    expect(
      await grant.open((await fileOf(tagged.asset)).readAsBytesSync()),
      tagged.asset.bytes,
    );
  });

  test('the number of the catalog only ever grows', () async {
    final path = archive();
    await import(path);
    final first = (await catalog()).number;
    await import(path);
    final second = (await catalog()).number;
    expect(second, greaterThan(first));
    // Even when the store starts anew with the same key.
    Directory(out).deleteSync(recursive: true);
    clock = clock.add(const Duration(hours: 1));
    await import(path);
    expect((await catalog()).number, greaterThan(second));
  });

  /// A newer export of one set (a picture less, new version), plus a new set.
  String second() {
    final library = const MemeLibrary().withImage(tagged).withImage(untagged);
    final path = p.join(temp.path, 'second.quizmo-memes.zip');
    File(path).writeAsBytesSync(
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
    return path;
  }

  test(
    'merges into an existing catalog: same id replaces, others stay',
    () async {
      await import(archive());

      final summary = await import(second());

      expect(summary.filesWritten, 0);
      expect(summary.alreadyStored, 2);
      expect(lines(await catalog()), [
        'set-animals v7 Animals 2',
        'set-classic v2 Classic 1',
        'set-new n1 New 1',
      ]);
      expect((await storedSet('set-classic')).images, hasLength(1));
      expect((await storedSet('set-animals')).images, hasLength(2));
      // Only the old content of the replaced set is left over.
      expect(summary.unused, 1);
      expect(names(), hasLength(10));
    },
  );

  test('prune deletes exactly what no set needs', () async {
    await import(archive());
    final summary = await import(second(), replaceAll: true, prune: true);
    expect(lines(await catalog()), [
      'set-classic v2 Classic 1',
      'set-new n1 New 1',
    ]);
    // Two old sets, two pictures and a poster.
    expect(summary.unused, 5);
    expect(summary.pruned, isTrue);
    expect(names(), hasLength(5));
    expect((await fileOf(tagged.asset)).existsSync(), isTrue);
    expect((await fileOf(video.asset)).existsSync(), isFalse);
  });

  test('another key shares nothing; prune removes the old blocks', () async {
    final path = archive();
    await import(path);
    final before = names();
    final other = LibraryKey.random();
    final summary = await import(path, with_: other);
    expect(summary.filesWritten, 5);
    expect(summary.unused, 8);
    expect(names(), hasLength(16));
    await import(path, with_: other, prune: true);
    expect(names(), hasLength(8));
    expect(names().toSet().intersection(before.toSet()), isEmpty);
  });

  test('a dry run checks everything and writes nothing', () async {
    final summary = await import(archive(), dryRun: true, prune: true);

    expect(summary.dryRun, isTrue);
    expect(summary.pictures, 5);
    expect(summary.filesWritten, 5);
    expect(summary.duplicates, 1);
    expect(Directory(out).existsSync(), isFalse);

    await import(archive());
    final before = names();
    await import(
      archive(),
      dryRun: true,
      prune: true,
      with_: LibraryKey.random(),
    );
    expect(names(), before);
  });

  test('an extracted archive folder gives the same store', () async {
    await import(archive());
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

    final summary = await import(folder, to: other);

    expect(summary.fromManifest, isTrue);
    expect(summary.filesWritten, 5);
    expect(names(other), names());
    expect((await catalog(other)).toJson(), (await catalog()).toJson());
  });

  group('the key file', () {
    late String file;
    setUp(() => file = p.join(temp.path, 'memes.quizmo-key'));

    test('is made once, with its QR code', () {
      final made = openLibraryKey(file, out);
      expect(made.created, isTrue);
      expect(LibraryKey.tryParse(File(file).readAsStringSync()), made.key);
      expect(decodeQrText(File('$file.png').readAsBytesSync()), made.key.text);
      final again = openLibraryKey(file, out);
      expect(again.created, isFalse);
      expect(again.key, made.key);
      expect('${made.key}', isNot(contains(made.key.text.split('|').last)));
    });

    Matcher refuses(String message) => throwsA(
      isA<MemeStoreException>().having(
        (e) => e.message,
        'message',
        contains(message),
      ),
    );

    test('never lies where the server would get it', () {
      expect(
        () => openLibraryKey(p.join(out, 'k.quizmo-key'), out),
        refuses('never does'),
      );
    });

    test('a forgotten key is no reason for a new one', () async {
      final first = openLibraryKey(file, out).key;
      await import(archive(), with_: first);
      final typo = p.join(temp.path, 'meme.quizmo-key');
      expect(() => openLibraryKey(typo, out), refuses('--new-key'));
      expect(File(typo).existsSync(), isFalse);
      final next = openLibraryKey(typo, out, newKey: true);
      expect(next.key, isNot(first));
      expect(
        () => openLibraryKey(typo, out, newKey: true),
        refuses('exists already'),
      );
    });

    test('something else is refused', () {
      File(file).writeAsStringSync('hello');
      expect(() => openLibraryKey(file, out), refuses('no key file'));
    });
  });

  test('the readable store of an older version is refused', () async {
    File(p.join(out, 'catalog.json'))
      ..createSync(recursive: true)
      ..writeAsStringSync('{"version":1,"sets":[]}');
    await expectLater(
      import(archive()),
      throwsA(
        isA<MemeStoreException>().having(
          (e) => e.message,
          'message',
          contains('unencrypted'),
        ),
      ),
    );
    expect(names(), ['catalog.json']);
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

    test('every folder is a set; boxes, posters, duplicates, skips', () async {
      final summary = await import(folder());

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
      // a, b, loop, its poster, root; two sets; the catalog.
      expect(names(), hasLength(8));

      final cats = await storedSet(summary.sets.first.id);
      expect(cats.images.map((image) => image.name), ['a', 'b', 'loop']);
      expect(cats.images[0].id, _sha(_png(50)));
      expect(cats.images[0].boxes, const [_box]);
      expect(cats.images[1].boxes, isEmpty);
      expect(cats.images[2].poster!.id, _sha(_jpg(70)));
      expect(cats.set.validationErrors, isEmpty);
      final root = await storedSet(summary.sets.last.id);
      expect(root.images.single.boxes, const [_box]);
    });

    test('importing the folder again keeps ids; a new picture changes '
        'the version only', () async {
      final root = folder();
      final first = await import(root);
      final again = await import(root);

      expect(again.filesWritten, 0);
      expect(again.sets.map((set) => set.id), first.sets.map((set) => set.id));
      expect(
        again.sets.map((set) => set.versionId),
        first.sets.map((set) => set.versionId),
      );
      expect((await catalog()).sets, hasLength(2));

      File(p.join(root, 'cats', 'c.png')).writeAsBytesSync(_png(90));
      final grown = await import(root);

      expect(grown.filesWritten, 1);
      expect(grown.sets.first.id, first.sets.first.id);
      expect(grown.sets.first.versionId, isNot(first.sets.first.versionId));
      expect(grown.sets.first.count, 4);
      expect(grown.sets.last.versionId, first.sets.last.versionId);
      expect((await catalog()).sets, hasLength(2));
    });

    test('a ZIP of plain folders works like the folder', () async {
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

      final summary = await import(path);
      final other = p.join(temp.path, 'store2');
      final fromFolder = await import(root, to: other);

      expect(summary.pictures, 4);
      expect((await catalog()).toJson(), (await catalog(other)).toJson());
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

    Future<void> expectRefused(String path, String message) async {
      await import(archive(name: 'good.quizmo-memes.zip'));
      final before = (await catalog()).encode();
      await expectLater(
        import(path),
        throwsA(
          isA<MemeStoreException>().having(
            (e) => e.message,
            'message',
            contains(message),
          ),
        ),
      );
      expect((await catalog()).encode(), before);
      expect(names().every(isBlockId), isTrue);
    }

    test('no ZIP at all', () async {
      final path = p.join(temp.path, 'noise.zip');
      File(path).writeAsBytesSync(List.filled(4000, 7));
      await expectRefused(path, 'not a valid ZIP');
    });

    test('a cut off ZIP', () async {
      final bytes = File(archive()).readAsBytesSync();
      final path = p.join(temp.path, 'cut.zip');
      File(path).writeAsBytesSync(bytes.sublist(0, bytes.length ~/ 2));
      await expectRefused(path, 'not a valid ZIP');
    });

    test('a picture with other content than its id', () async {
      await expectRefused(
        broken((files) => files['Classic/meme10.png'] = _png(11)),
        'Classic/meme10.png',
      );
    });

    test('a missing picture', () async {
      await expectRefused(
        broken((files) => files.remove('Classic/meme20.png')),
        'missing',
      );
    });

    test('a damaged set.json, manifest or sidecar', () async {
      await expectRefused(
        broken((files) => files['Classic/set.json'] = utf8.encode('{')),
        'Classic/',
      );
      await expectRefused(
        broken((files) => files['manifest.json'] = utf8.encode('[]')),
        'manifest.json',
      );
      await expectRefused(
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

    test('an archive of a newer Quizmo', () async {
      await expectRefused(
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

    test('nothing to import, a missing input, a broken catalog', () async {
      final empty = Directory(p.join(temp.path, 'empty'))..createSync();
      await expectRefused(empty.path, 'No meme templates');
      await expectRefused(p.join(temp.path, 'nowhere.zip'), 'does not exist');

      final file = File(p.join(out, await key.catalogBlock()));
      final damaged = file.readAsBytesSync()..last ^= 1;
      file.writeAsBytesSync(damaged);
      await expectLater(import(archive()), throwsA(isA<MemeStoreException>()));
      expect(file.readAsBytesSync(), damaged);
    });

    test(
      'files of an archive outside its sets are listed, not imported',
      () async {
        final summary = await import(
          broken((files) => files['Classic/extra.png'] = _png(99)),
        );
        expect(summary.skipped.single, contains('Classic/extra.png'));
        final extra = await key.grantFor(_sha(_png(99)), 'image/png');
        expect(names(), isNot(contains(extra.blockId)));
      },
    );
  });

  test('catalog merge keeps the order and replaces by id', () {
    const a = MemeStoreCatalogEntry(
      id: 'a',
      versionId: '1',
      name: 'A',
      count: 1,
      hash: '',
    );
    const b = MemeStoreCatalogEntry(
      id: 'b',
      versionId: '1',
      name: 'B',
      count: 2,
      hash: '',
    );
    const b2 = MemeStoreCatalogEntry(
      id: 'b',
      versionId: '2',
      name: 'B',
      count: 3,
      hash: '',
    );
    const c = MemeStoreCatalogEntry(
      id: 'c',
      versionId: '1',
      name: 'C',
      count: 4,
      hash: '',
    );
    final merged = const MemeStoreCatalog(sets: [a, b])
        .merged([c, b2], number: 5);
    expect(merged.number, 5);
    expect(merged.sets.map((e) => '${e.id}${e.versionId}'), ['a1', 'b2', 'c1']);
    expect(MemeStoreCatalog.decode(merged.encode()).sets.map((e) => e.count), [
      1,
      3,
      4,
    ]);
  });

  test('names and file kinds of the input', () {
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
