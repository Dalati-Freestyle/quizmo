/// A whole library from device to device (#222) and through a file (#224),
/// with real files, a real transfer and a failing store.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/backend/handover/handover_platform_io.dart';
import 'package:quizmo/core/data/media_store.dart';
import 'package:quizmo/core/data/media_store_io.dart';
import 'package:quizmo/core/data/meme_cleanup_progress.dart';
import 'package:quizmo/core/data/meme_library_repository.dart';
import 'package:quizmo/core/data/question_pool_repository.dart';
import 'package:quizmo/core/data/quiz_history.dart';
import 'package:quizmo/core/data/quiz_repository.dart';
import 'package:quizmo/core/engine/meme_cleanup.dart';
import 'package:quizmo/core/handover/handover_client.dart';
import 'package:quizmo/core/handover/handover_session.dart';
import 'package:quizmo/core/library/library_document.dart';
import 'package:quizmo/core/library/library_files.dart';
import 'package:quizmo/core/library/library_media.dart';
import 'package:quizmo/core/library/library_sync.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/library_sync/library_sync_service.dart';
import 'package:quizmo/presentation/memes/meme_library_access.dart';

MediaAsset _picture(int width) => MediaAsset.upload(
  Uint8List.fromList(
    img.encodePng(
      img.Image(width: width, height: 20)..clear(img.ColorRgb8(width, 9, 9)),
    ),
  ),
  'png',
);

/// A store of one library that can be told to fail.
final class _Store implements QuizLibraryStore {
  String? contents;
  bool full = false;

  @override
  Future<String?> read() async => contents;

  @override
  Future<void> write(String next) async {
    if (full) throw const QuizRepositoryException('full');
    contents = next;
  }
}

/// One device with stores of its own; [folder] keeps media in real files.
final class _Device {
  _Device(String id, {Directory? folder})
    : media = folder == null
          ? MemoryMediaStore()
          : FileMediaStore(() async => Directory('${folder.path}/$id-media')),
      device = LibraryDevice(id: id, name: id);

  final LibraryDevice device;
  final MediaStore media;
  final quizStore = _Store();
  final memeStore = _Store();
  final poolStore = _Store();
  final historyStore = _Store();
  final cleanupStore = _Store();

  late final quizzes = PersistentQuizRepository(store: quizStore, media: media);
  late final history = QuizHistoryRepository(historyStore, media: media);
  late final memes = MemeLibraryAccess(
    MemeLibraryRepository(memeStore, media: media),
  );
  late final service = LibrarySyncService(
    quizzes: quizzes,
    history: history,
    memes: memes,
    pool: QuestionPoolRepository(poolStore, media: media),
    cleanup: MemeCleanupProgress(cleanupStore),
    media: media,
    self: device,
    now: () => DateTime.utc(2026, 12, 19),
  );

  List<String?> get stored => [
    quizStore.contents,
    memeStore.contents,
    poolStore.contents,
    cleanupStore.contents,
  ];
}

void main() {
  late Directory folder;
  setUp(() async {
    folder = await Directory.systemTemp.createTemp('quizmo-library-test');
  });
  tearDown(() => folder.delete(recursive: true));

  final at = DateTime.utc(2026, 12, 1);

  Future<_Device> filled(String id, {bool files = true}) async {
    final device = _Device(id, folder: files ? folder : null);
    final library = await device.memes.update((library) {
      final (next, set) = library.createSet('Klassiker');
      return next
          .addToSet(set.id, [
            for (var i = 30; i < 36; i++)
              MemeImage(asset: _picture(i), name: 'meme$i'),
          ])
          .withFeedback({
            _picture(30).id: const MemeTemplateFeedback(bad: 2, used: 3),
          });
    });
    Quiz quiz(String id) => Quiz(
      id: id,
      name: 'Quiz $id',
      description: 'd',
      category: 'c',
      createdAt: at,
      updatedAt: at,
    );
    await device.quizzes.saveAll([
      quiz('q').copyWith(
        questions: [
          ShortAnswerQuestion(
            id: 'q1',
            prompt: 'Was ist das?',
            acceptedAnswers: const ['Bild'],
            media: [ImageAttachment(asset: _picture(77))],
          ),
        ],
      ),
      quiz('party')
          .copyWith(format: MemeFormat(sets: [library.sets.values.single.ref])),
    ]);
    final session = MemeCleanup(memeCleanupQueue(library))
      ..decide(MemeCleanupChoice.keep);
    await MemeCleanupProgress(device.cleanupStore).replace(session.toJson());
    return device;
  }

  Future<void> checkArrived(_Device from, _Device to) async {
    final quizzes = await to.quizzes.loadAll();
    expect(quizzes.map((quiz) => quiz.id), ['q', 'party']);
    final media = quizzes.first.questions.single.media.single;
    expect((media as ImageAttachment).asset.bytes, _picture(77).bytes);
    final memes = await to.memes.load();
    expect(memes.images, hasLength(6));
    for (final image in memes.images.values) {
      expect('${sha256.convert(image.asset.bytes!)}', image.id);
    }
    expect(memes.missing((quizzes.last.format as MemeFormat).sets), isEmpty);
    expect(memes.feedback[_picture(30).id]!.used, 3);
    final there = MemeCleanup.resume(
      await from.memes.load(),
      (await from.service.load()).cleanup!,
    )!;
    final here = MemeCleanup.resume(memes, (await to.service.load()).cleanup!)!;
    expect(here.current, there.current);
    expect(here.queue, there.queue);
    // Read again from the disk, like after a restart.
    final restarted = await MemeLibraryRepository(
      to.memeStore,
      media: to.media,
    ).load();
    expect(restarted.images.values.every((i) => i.asset.bytes != null), isTrue);
  }

  test('through a file, twice, and from app to browser', () async {
    final phone = await filled('phone');
    final document = await phone.service.document(await phone.service.load());
    final path = '${folder.path}/library.quizmo-library';
    await writeLibraryTo(path, document);
    expect(
      File(path).readAsBytesSync(),
      libraryFileBytes(document),
      reason: 'the same file from an app and a browser',
    );

    // Browsers keep media in memory.
    for (final pc in [_Device('pc', folder: folder), _Device('browser')]) {
      final opened = await openLibrary(openLibraryFile(path));
      var read = 0;
      Future<void> take(LibrarySyncMode mode) => pc.service.take(
        opened.document,
        mode: mode,
        read: (batch) {
          read += batch.length;
          return opened.read(batch);
        },
      );
      expect(await pc.service.missing(opened.document), hasLength(7));
      await take(LibrarySyncMode.overwrite);
      expect(read, 7);
      await checkArrived(phone, pc);
      final before = pc.stored;
      for (final mode in LibrarySyncMode.values) {
        await take(mode);
        expect(read, 7, reason: 'known pictures are not read again');
        expect(pc.stored, before);
      }
    }
  });

  test('a damaged, cut or newer file changes nothing', () async {
    final phone = await filled('phone', files: false);
    final document = await phone.service.document(await phone.service.load());
    final good = libraryFileBytes(document);
    Future<void> refused(Uint8List bytes, String why) => expectLater(
      openLibrary(MemoryLibraryBytes(bytes)),
      throwsA(isA<LibraryDocumentException>()),
      reason: why,
    );
    await refused(Uint8List(3), 'too short');
    await refused(Uint8List.fromList(List.filled(500, 65)), 'another file');
    await refused(Uint8List.sublistView(good, 0, good.length - 1), 'cut off');
    await refused(Uint8List.fromList(good)..[60] ^= 1, 'document changed');

    // A changed picture shows when it is read, before anything is saved.
    final pc = _Device('pc', folder: folder);
    final broken = await openLibrary(
      MemoryLibraryBytes(Uint8List.fromList(good)..[good.length - 5] ^= 1),
    );
    await expectLater(
      pc.service.take(
        broken.document,
        read: broken.read,
        mode: LibrarySyncMode.overwrite,
      ),
      throwsA(isA<LibraryDocumentException>()),
    );
    expect(pc.stored, everyElement(isNull));
    expect(await pc.media.listIds(), isEmpty);

    for (final field in ['version', 'schemaVersion']) {
      final json = String.fromCharCodes(document.encode())
          .replaceFirst(RegExp('"$field":\\d+'), '"$field":999');
      expect(
        () => LibraryDocument.decode(Uint8List.fromList(json.codeUnits)),
        throwsA(same(LibraryDocumentException.update)),
      );
    }
  });

  test('a failure while saving is taken back', () async {
    final phone = await filled('phone');
    final pc = _Device('pc', folder: folder);
    await pc.memes.update((library) => library.createSet('Meins').$1);
    final before = (await pc.memes.load()).sets;
    final document = await phone.service.document(await phone.service.load());
    final file = MemoryLibraryBytes(libraryFileBytes(document));
    final opened = await openLibrary(file);
    for (final store in [pc.quizStore, pc.poolStore]) {
      store.full = true;
      await expectLater(
        pc.service.take(
          opened.document,
          read: opened.read,
          mode: LibrarySyncMode.overwrite,
        ),
        throwsA(isA<Exception>()),
      );
      store.full = false;
      expect((await pc.memes.load()).sets, before);
      expect(await pc.quizzes.loadAll(), isEmpty);
    }
    // The second try works.
    await pc.service.take(
      opened.document,
      read: opened.read,
      mode: LibrarySyncMode.overwrite,
    );
    expect(await pc.quizzes.loadAll(), hasLength(2));
  });

  test('a replaced quiz stays in the version history', () async {
    final phone = await filled('phone');
    final pc = await filled('pc');
    final mine = (await pc.quizzes.loadAll()).first.copyWith(name: 'Meins');
    await pc.quizzes.save(mine);
    final document = await phone.service.document(await phone.service.load());
    final opened = await openLibrary(
      MemoryLibraryBytes(libraryFileBytes(document)),
    );
    // Merging without an answer never starts to save.
    final before = pc.stored;
    await expectLater(
      pc.service.take(
        opened.document,
        read: opened.read,
        mode: LibrarySyncMode.merge,
      ),
      throwsA(isA<LibraryChangedException>()),
    );
    expect(pc.stored, before);
    await pc.service.take(
      opened.document,
      read: opened.read,
      mode: LibrarySyncMode.overwrite,
    );
    expect((await pc.quizzes.loadAll()).first.name, 'Quiz q');
    final history = await pc.history.load();
    final versions = history.versionsOf('q');
    final old = await pc.history.restoreVersion(
      history,
      versions[versions.length - 2],
    );
    expect(old.name, 'Meins');
    expect(
      (old.questions.single.media.single as ImageAttachment).asset.bytes,
      _picture(77).bytes,
    );
  });

  test('from app to app in the LAN, only what is missing', () async {
    final phone = await filled('phone');
    final pc = _Device('pc', folder: folder);
    Future<int> sync() async {
      late LibraryDocument sent;
      final server = await HandoverServer.start(
        port: 0,
        file: (_) async {
          sent = await phone.service.document(await phone.service.load());
          return sent.encode();
        },
        media: (id) => libraryMediumOf(sent, id),
        offer: (hash, bytes) => HandoverOffer(
          title: 'Bibliothek',
          kind: HandoverKind.library,
          items: 3,
          bytes: bytes,
          sha256: hash,
          mediaBytes: sent.mediaBytes,
        ),
      );
      try {
        server.session.changes
            .firstWhere((phase) => phase == HandoverPhase.asked)
            .then((_) => server.session.decide(allow: true))
            .ignore();
        final client = HandoverClient(
          server.links.first.replace(host: '127.0.0.1'),
          pollInterval: const Duration(milliseconds: 10),
          pieceBytes: 50,
        );
        final offer = await client.offer();
        expect(offer.mediaBytes, sent.mediaBytes);
        await client.ask('pc');
        final file = await client.fetch(
          offer,
          await createHandoverSink(),
          last: false,
        );
        expect(server.session.phase, HandoverPhase.sending);
        final document = LibraryDocument.decode(
          await readHandoverFile(file.path!),
        );
        await deleteHandoverFile(file.path!);
        await expectLater(
          client.medium('0' * 64, 10),
          throwsA(HandoverException.gone),
        );
        await pc.service.take(
          document,
          mode: LibrarySyncMode.overwrite,
          read: (batch) => fetchLibraryMedia(batch, client.medium),
        );
        await client.finish();
        expect(server.session.phase, HandoverPhase.done);
        return server.session.mediaSent;
      } finally {
        await server.stop();
      }
    }

    expect(await sync(), greaterThan(0));
    await checkArrived(phone, pc);
    expect(await sync(), 0, reason: 'no picture travels twice');
  });
}
