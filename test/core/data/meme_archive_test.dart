/// Meme sets as ZIP (#116): export, import, alignment, merge, box conflicts
/// and the duplicate check.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/core/data/meme_archive.dart';
import 'package:quizmo/core/data/meme_archive_file.dart';
import 'package:quizmo/core/data/meme_import.dart';
import 'package:quizmo/core/engine/meme_duplicates.dart';
import 'package:quizmo/core/models/models.dart';

Uint8List _png(int width, {int shade = 0, bool stripes = false}) =>
    Uint8List.fromList(
      img.encodePng(
        img.Image(width: width, height: width ~/ 2)
          ..clear(img.ColorRgb8(shade, shade, shade))
          ..let((image) {
            if (stripes) {
              for (var x = 0; x < image.width; x += 4) {
                img.drawLine(
                  image,
                  x1: x,
                  y1: 0,
                  x2: x,
                  y2: image.height - 1,
                  color: img.ColorRgb8(255, 255, 255),
                );
              }
            }
          }),
      ),
    );

extension<T> on T {
  T let(void Function(T) action) {
    action(this);
    return this;
  }
}

MemeImage _meme(
  int width, {
  List<MemeTextBox> boxes = const [],
  String? name,
}) => MemeImage(
  asset: MediaAsset.upload(_png(width, shade: width), 'png'),
  name: name ?? 'meme$width',
  boxes: boxes,
);

const _box = MemeTextBox(left: 0.1, top: 0.1, right: 0.9, bottom: 0.3);

void main() {
  final random = math.Random(7);

  (MemeLibrary, MemeSet) library(
    List<MemeImage> images, {
    String name = 'classic',
  }) {
    var (lib, set) = const MemeLibrary().createSet(name, random: random);
    lib = lib.addToSet(set.id, images, random: random);
    return (lib, lib.sets[set.id]!);
  }

  test('a set round-trips through the ZIP with ids, order and boxes', () {
    final (lib, set) = library([
      _meme(20, boxes: [_box]),
      _meme(30),
    ]);
    final quiz = Quiz(
      id: 'meme-quiz',
      name: 'Memes',
      description: 'd',
      category: 'c',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
      format: MemeFormat(sets: [set.ref]),
    );
    final zip = encodeMemeArchive(lib, [set], quiz: quiz);
    final archive = decodeMemeArchive(zip);
    expect(archive.quiz, quiz);
    final incoming = archive.sets.single;
    expect(incoming.set, set);
    expect(incoming.images.map((i) => i.id), set.imageIds);
    expect(incoming.images.first.boxes, [_box]);
    // The bytes are unchanged.
    expect(
      incoming.images.first.asset.data,
      lib.images[set.imageIds.first]!.asset.data,
    );

    final names = ZipDecoder().decodeBytes(zip).files.map((f) => f.name);
    expect(
      names,
      containsAll([
        'manifest.json',
        'classic/set.json',
        'classic/meme20.png',
        'classic/meme20.json',
      ]),
    );
  });

  test('plain folders become new sets, root pictures a fallback set', () {
    final archive = Archive()
      ..addFile(ArchiveFile.bytes('privat/a.png', _png(20)))
      ..addFile(
        ArchiveFile.bytes(
          'privat/a.json',
          utf8.encode(
            jsonEncode({
              'boxes': [_box.toJson()],
            }),
          ),
        ),
      )
      ..addFile(ArchiveFile.bytes('classic/b.png', _png(30)))
      ..addFile(ArchiveFile.bytes('loose.png', _png(40)))
      ..addFile(ArchiveFile.bytes('classic/notes.txt', utf8.encode('x')))
      ..addFile(ArchiveFile.bytes('__MACOSX/classic/._b.png', [1, 2]));
    final read = decodeMemeArchive(
      Uint8List.fromList(ZipEncoder().encode(archive)),
      fallbackName: 'Ordner',
    );
    expect(read.sets.map((s) => s.set.name).toSet(), {
      'privat',
      'classic',
      'Ordner',
    });
    final privat = read.sets.firstWhere((s) => s.set.name == 'privat');
    expect(privat.images.single.boxes, [_box]);
    expect(privat.images.single.name, 'a');
    expect(read.skipped, ['classic/notes.txt']);
  });

  test('broken or newer archives import nothing', () {
    expect(
      () => decodeMemeArchive(Uint8List.fromList([1, 2, 3])),
      throwsA(isA<MemeArchiveException>()),
    );
    final newer = Archive()
      ..addFile(
        ArchiveFile.bytes(
          'manifest.json',
          utf8.encode(
            jsonEncode({
              'schemaVersion': Quiz.currentSchemaVersion + 1,
              'kind': memeArchiveKind,
            }),
          ),
        ),
      );
    expect(
      () => decodeMemeArchive(Uint8List.fromList(ZipEncoder().encode(newer))),
      throwsA(isA<MemeArchiveUpdateRequiredException>()),
    );
    // A picture whose bytes do not match its id.
    final (lib, set) = library([_meme(20)]);
    final zip = ZipDecoder().decodeBytes(encodeMemeArchive(lib, [set]));
    final tampered = Archive();
    for (final file in zip.files) {
      tampered.addFile(
        ArchiveFile.bytes(
          file.name,
          file.name.endsWith('.png') ? _png(21) : file.readBytes()!,
        ),
      );
    }
    expect(
      () =>
          decodeMemeArchive(Uint8List.fromList(ZipEncoder().encode(tampered))),
      throwsA(
        isA<MemeArchiveException>().having(
          (e) => e.message,
          'message',
          contains('Prüfsumme'),
        ),
      ),
    );
    // A file that is no picture is reported as such, not as damaged.
    final notPicture = Archive();
    for (final file in zip.files) {
      notPicture.addFile(
        ArchiveFile.bytes(
          file.name,
          file.name.endsWith('.png')
              ? utf8.encode('kein Bild')
              : file.readBytes()!,
        ),
      );
    }
    expect(
      () => decodeMemeArchive(
        Uint8List.fromList(ZipEncoder().encode(notPicture)),
      ),
      throwsA(
        isA<MemeArchiveException>().having(
          (e) => e.message,
          'message',
          contains('kein gültiges'),
        ),
      ),
    );
  });

  test('the apps read an archive from its file, entry by entry', () {
    final (lib, set) = library([_meme(20), _meme(30)]);
    final dir = Directory.systemTemp.createTempSync('quizmo-meme-zip');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/sets.quizmo-memes.zip')
      ..writeAsBytesSync(encodeMemeArchive(lib, [set]));
    final archive = decodeMemeArchiveFile(file.path);
    expect(archive.sets.single.images.map((i) => i.id), set.imageIds);
    // A broken or missing file imports nothing.
    final broken = File('${dir.path}/broken.zip')..writeAsBytesSync([1, 2, 3]);
    expect(
      () => decodeMemeArchiveFile(broken.path),
      throwsA(isA<MemeArchiveException>()),
    );
    expect(
      () => decodeMemeArchiveFile('${dir.path}/missing.zip'),
      throwsA(isA<MemeArchiveException>()),
    );
  });

  test('imported pictures keep their raw bytes and no view of the archive', () {
    final (lib, set) = library([_meme(20), _meme(30)]);
    final bytes = encodeMemeArchive(lib, [set]);
    final archive = decodeMemeArchive(bytes);
    for (final image in archive.sets.single.images) {
      final raw = image.asset.bytes!;
      // Its own buffer: the archive can be freed after the import.
      expect(raw.lengthInBytes, raw.buffer.lengthInBytes);
      expect(raw.buffer, isNot(same(bytes.buffer)));
      expect(image.asset.id, lib.images[image.id]!.asset.id);
    }
  });

  group('import of a known set', () {
    test('only new pictures are stored, align drops surplus local ones', () {
      final a = _meme(20);
      final b = _meme(30);
      final c = _meme(40);
      // The other device: set with a, b (its version).
      final (theirs, theirSet) = library([a, b]);
      // This device: same set id, but a, c.
      final mine = const MemeLibrary()
          .withImage(a)
          .withImage(c)
          .withSet(
            theirSet.copyWith(versionId: 'local-v', imageIds: [a.id, c.id]),
          );
      final archive = decodeMemeArchive(encodeMemeArchive(theirs, [theirSet]));
      final plan = planMemeImport(mine, archive).single;
      expect(plan.isNew, isFalse);
      expect(plan.newImageIds, [b.id]);
      expect(plan.surplusImageIds, [c.id]);

      final aligned = applyMemeImport(mine, [plan], random: random);
      expect(aligned.sets[theirSet.id], theirSet);
      expect(aligned.images.keys, containsAll([a.id, b.id, c.id]));

      final merged = applyMemeImport(
        mine,
        [plan],
        decisions: {
          theirSet.id: const MemeSetDecision(mode: MemeSetImportMode.merge),
        },
        random: random,
      );
      final set = merged.sets[theirSet.id]!;
      expect(set.imageIds, [a.id, c.id, b.id]);
      expect(set.versionId, isNot('local-v'));
      expect(set.versionId, isNot(theirSet.versionId));

      final excluded = applyMemeImport(
        mine,
        [plan],
        decisions: {
          theirSet.id: MemeSetDecision(
            mode: MemeSetImportMode.merge,
            excludedImageIds: {b.id},
          ),
        },
      );
      expect(excluded.sets[theirSet.id]!.versionId, 'local-v');
      expect(excluded.images.containsKey(b.id), isFalse);
    });

    test('box conflicts keep local or imported boxes, never a mix', () {
      final tagged = _meme(20, boxes: [_box]);
      final (theirs, set) = library([tagged]);
      final other = tagged.copyWith(
        boxes: [_box.copyWith(top: 0.5, bottom: 0.7)],
      );
      final mine = const MemeLibrary().withImage(other).withSet(set);
      final plan = planMemeImport(
        mine,
        decodeMemeArchive(encodeMemeArchive(theirs, [set])),
      ).single;
      expect(plan.boxConflicts.single.imageId, tagged.id);
      expect(
        applyMemeImport(mine, [plan]).images[tagged.id]!.boxes,
        other.boxes,
      );
      expect(
        applyMemeImport(
          mine,
          [plan],
          boxChoices: {tagged.id: MemeBoxChoice.imported},
        ).images[tagged.id]!.boxes,
        [_box],
      );
    });

    test('copy and skip', () {
      final (theirs, set) = library([_meme(20)]);
      final mine = const MemeLibrary().withSet(
        set.copyWith(imageIds: const []),
      );
      final plan = planMemeImport(
        mine,
        decodeMemeArchive(encodeMemeArchive(theirs, [set])),
      ).single;
      final copied = applyMemeImport(
        mine,
        [plan],
        decisions: {
          set.id: const MemeSetDecision(mode: MemeSetImportMode.copy),
        },
        random: random,
      );
      expect(copied.sets, hasLength(2));
      expect(
        applyMemeImport(
          mine,
          [plan],
          decisions: {
            set.id: const MemeSetDecision(mode: MemeSetImportMode.skip),
          },
        ),
        mine,
      );
    });

    test('quizzes follow the current set versions', () {
      final (lib, set) = library([_meme(20)]);
      final quiz = Quiz(
        id: 'q',
        name: 'n',
        description: 'd',
        category: 'c',
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
        format: MemeFormat(sets: [set.ref.copyWithVersion('old')]),
      );
      final updated = withCurrentSetVersions(quiz, lib);
      expect((updated.format as MemeFormat).sets.single, set.ref);
      expect(withCurrentSetVersions(updated, lib), same(updated));
    });
  });

  group('duplicate check', () {
    test('alike pictures form groups, also of three', () {
      // A smooth picture, the same in a higher resolution, and another one.
      Uint8List gradient({required bool reversed}) {
        final image = img.Image(width: 64, height: 32);
        for (var y = 0; y < 32; y++) {
          for (var x = 0; x < 64; x++) {
            final v = reversed ? x * 4 : 255 - x * 4;
            image.setPixelRgb(x, y, v, (y * 8 + x) % 256, v ~/ 2);
          }
        }
        return Uint8List.fromList(img.encodePng(image));
      }

      final small = gradient(reversed: false);
      final large = Uint8List.fromList(
        img.encodePng(img.copyResize(img.decodePng(small)!, width: 128)),
      );
      final other = gradient(reversed: true);
      final infos = {
        'small': memePictureInfo(small)!,
        'large': memePictureInfo(large)!,
        'large2': memePictureInfo(large)!,
        'other': memePictureInfo(other)!,
      };
      final groups = similarMemeGroups(infos, maxDistance: 6);
      expect(groups, [
        ['small', 'large', 'large2'],
      ]);
      expect(
        hashDistance(infos['small']!.hash, infos['other']!.hash),
        greaterThan(6),
      );
      final images = [
        MemeImage(asset: MediaAsset.upload(small, 'png')),
        MemeImage(asset: MediaAsset.upload(large, 'png')),
      ];
      expect(
        recommendedMemeToKeep(images, {
          images[0].id: infos['small']!,
          images[1].id: infos['large']!,
        }),
        images[1].id,
      );
    });

    test('undecodable bytes have no info', () {
      expect(memePictureInfo(Uint8List.fromList([1, 2, 3])), isNull);
    });
  });
}

extension on MemeSetRef {
  MemeSetRef copyWithVersion(String version) =>
      MemeSetRef(id: id, versionId: version, name: name);
}
