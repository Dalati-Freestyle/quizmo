/// Meme libraries larger than the memory of a phone: pictures stay in files
/// from the import to the picture on screen.
library;

import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:quizmo/core/data/media_store_io.dart';
import 'package:quizmo/core/data/meme_archive.dart';
import 'package:quizmo/core/data/meme_archive_file_io.dart';
import 'package:quizmo/core/data/meme_import.dart';
import 'package:quizmo/core/data/meme_library_repository.dart';
import 'package:quizmo/core/data/quiz_repository.dart';
import 'package:quizmo/core/models/models.dart';

MemeImage _template(int width) => MemeImage(
  asset: MediaAsset.upload(
    img.encodePng(img.Image(width: width, height: 10)),
    'png',
  ),
  name: 'meme$width',
);

class _Document implements QuizLibraryStore {
  String? contents;
  @override
  Future<String?> read() async => contents;
  @override
  Future<void> write(String value) async => contents = value;
}

void main() {
  late Directory folder;
  late FileMediaStore store;
  late _Document document;
  late String zip;
  late MemeSet set;

  Directory media() => Directory(p.join(folder.path, 'media'));
  Directory incoming() => Directory(p.join(folder.path, 'media-incoming'));
  MemeLibraryRepository repository() =>
      MemeLibraryRepository(document, media: store);
  int files(Directory directory) => directory.existsSync()
      ? directory.listSync(recursive: true).whereType<File>().length
      : 0;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('quizmo-big');
    store = FileMediaStore(() async => media());
    document = _Document();
    zip = p.join(folder.path, 'set.zip');
    var (library, created) = const MemeLibrary().createSet('GIFs');
    library = library.addToSet(created.id, [
      for (var i = 1; i <= 5; i++) _template(i * 10),
    ]);
    set = library.sets[created.id]!;
    encodeMemeArchiveFile(zip, library, [set]);
  });
  tearDown(() => folder.deleteSync(recursive: true));

  Future<MemeLibrary> import({bool save = true}) async {
    final repo = repository();
    final before = await repo.load();
    final staging = (await repo.createStaging())!;
    final path = zip;
    // As in the app: the staging place travels to the isolate and back.
    final archive = await Isolate.run(
      () => decodeMemeArchiveFile(path, staging: staging),
    );
    for (final image in archive.sets.single.images) {
      expect(image.asset.source, isNotNull);
    }
    final next = applyMemeImport(before, planMemeImport(before, archive));
    if (save) await repo.save(next);
    await staging.dispose();
    return next;
  }

  test('an import moves files and reads them only when asked', () async {
    final library = await import();
    expect(files(media()), 5);
    expect(files(incoming()), 0);
    expect(document.contents, isNot(contains('"data"')));
    // The library in memory follows the moved files.
    final image = library.imagesOf(set).first;
    expect(image.asset.hasData, isTrue);
    expect(image.asset.bytes, _template(10).asset.bytes);
    expect(image.asset.aspectRatio, 1);
    expect(image.asset.data, _template(10).asset.data);

    // After a start as well, without reading any picture.
    store = FileMediaStore(() async => media());
    final loaded = await repository().load();
    expect(loaded, library);
    expect(
      loaded.images.values.every((image) => image.asset.source != null),
      isTrue,
    );
    expect(loaded.imagesOf(set).last.stillBytes, isNotEmpty);

    // A second import finds everything there already.
    await import();
    expect(files(media()), 5);
  });

  test('a cancelled import leaves nothing', () async {
    await import(save: false);
    expect(files(media()), 0);
    expect(files(incoming()), 0);
    expect(document.contents, isNull);
  });

  test('what a crash left behind goes with the next start', () async {
    await repository().createStaging();
    File(p.join(incoming().path, 'left')).writeAsStringSync('x');
    store = FileMediaStore(() async => media());
    await store.contains('x');
    expect(incoming().existsSync(), isFalse);
  });

  test('changing boxes writes no picture', () async {
    final library = await import();
    final before = {
      for (final file in media().listSync(recursive: true).whereType<File>())
        file.path: file.lastModifiedSync(),
    };
    final image = library.images.values.first;
    await repository().save(
      library.withImage(image.copyWith(boxes: MemeTextBox.classic)),
    );
    expect({
      for (final file in media().listSync(recursive: true).whereType<File>())
        file.path: file.lastModifiedSync(),
    }, before);
  });

  test('a damaged archive is refused and keeps nothing', () async {
    final bytes = File(zip).readAsBytesSync();
    // One byte inside the first picture.
    final at = String.fromCharCodes(bytes).indexOf('IHDR') + 6;
    bytes[at] = bytes[at] ^ 0xFF;
    File(zip).writeAsBytesSync(bytes);
    await expectLater(import(), throwsA(isA<MemeArchiveException>()));
    expect(files(media()), 0);
  });

  test('the file and the bytes of an archive are the same', () async {
    final library = await import();
    final bytes = encodeMemeArchive(library, [set]);
    expect(decodeMemeArchive(bytes).sets.single.set, set);
  });
}
