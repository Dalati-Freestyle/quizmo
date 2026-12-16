/// The shared media store (#125): libraries keep small index documents, the
/// bytes live once per SHA-256 id; saves write only new media; old
/// documents with embedded media move over losslessly.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/media_documents.dart';
import 'package:quizmo/core/data/media_store.dart';
import 'package:quizmo/core/data/media_store_io.dart';
import 'package:quizmo/core/data/meme_library_repository.dart';
import 'package:quizmo/core/data/question_pool_repository.dart';
import 'package:quizmo/core/data/quiz_history.dart';
import 'package:quizmo/core/data/quiz_repository.dart';
import 'package:quizmo/core/models/models.dart';

Uint8List _jpeg(int seed, [int size = 2048]) {
  final bytes = Uint8List(size);
  for (var i = 0; i < size; i++) {
    bytes[i] = (i * 31 + seed * 17) & 0xff;
  }
  bytes
    ..[0] = 0xFF
    ..[1] = 0xD8
    ..[2] = 0xFF
    ..[3] = seed & 0xff;
  return bytes;
}

MediaAsset _asset(int seed) => MediaAsset.upload(_jpeg(seed), 'jpg');

Quiz _quiz(String id, List<int> seeds) => Quiz(
  id: id,
  name: 'Quiz $id',
  description: 'd',
  category: 'c',
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
  questions: [
    for (final seed in seeds)
      TrueFalseQuestion(
        id: '$id-q$seed',
        prompt: 'Frage $seed',
        correctAnswer: true,
        media: [ImageAttachment(asset: _asset(seed))],
      ),
  ],
);

final class _Store implements QuizLibraryStore {
  String? contents;
  int writes = 0;
  @override
  Future<String?> read() async => contents;
  @override
  Future<void> write(String value) async {
    writes++;
    contents = value;
  }
}

void main() {
  group('assets', () {
    test('raw bytes and Base64 are the same asset', () {
      final bytes = _jpeg(1);
      final upload = MediaAsset.upload(bytes, 'jpg');
      final raw = MediaAsset.raw(
        id: upload.id,
        mimeType: upload.mimeType,
        bytes: bytes,
      );
      expect(raw, upload);
      expect(raw.data, upload.data);
      expect(raw.bytes, same(bytes));
      expect(raw.toJson(), upload.toJson());
    });

    test('documents give their media to the collector and get them back', () {
      final quiz = _quiz('a', [1, 2]);
      final encoded = MediaDocuments.encode(quiz.toJson);
      expect(encoded.document, startsWith('{"mediaStore":1'));
      expect(encoded.document, isNot(contains('"data"')));
      expect(encoded.media.keys, hasLength(2));
      final ids = MediaDocuments.referencedIds(jsonDecode(encoded.document));
      expect(ids, encoded.media.keys.toSet());
      final back = MediaAsset.provideFrom(
        (id) => encoded.media[id]?.bytes,
        () => Quiz.fromJson(jsonDecode(encoded.document) as JsonMap),
      );
      expect(back, quiz);
      final image = back.questions.first.media.first as ImageAttachment;
      expect(image.asset.bytes, encoded.media[image.asset.id]!.bytes);
    });
  });

  group('repositories', () {
    test(
      'memes: a small change writes the index, never the pictures',
      () async {
        final store = _Store();
        final media = MemoryMediaStore();
        final repository = MemeLibraryRepository(store, media: media);
        var (library, set) = const MemeLibrary().createSet('s');
        library = library.addToSet(set.id, [
          for (var i = 0; i < 5; i++) MemeImage(asset: _asset(i), name: 'm$i'),
        ]);
        await repository.save(library);
        expect(media.writes, 5);
        expect(store.contents!.length, lessThan(5 * 2048));
        final loaded = await repository.load();
        expect(loaded, library);
        expect(loaded.images.values.first.asset.bytes, isNotNull);
        final changed = loaded.renameSet(set.id, 'Neu');
        await repository.save(changed);
        expect(media.writes, 5, reason: 'no picture written again');
        expect((await repository.load()).sets[set.id]!.name, 'Neu');
      },
    );

    test('memes: an old document moves over without loss', () async {
      var (library, set) = const MemeLibrary().createSet('s');
      library = library.addToSet(set.id, [
        for (var i = 0; i < 3; i++) MemeImage(asset: _asset(10 + i)),
      ]);
      final store = _Store()..contents = library.encode();
      final media = MemoryMediaStore();
      final loaded = await MemeLibraryRepository(store, media: media).load();
      expect(loaded, library);
      expect(MediaDocuments.isIndex(store.contents!), isTrue);
      expect(media.entries.keys, unorderedEquals(library.images.keys));
      // And it reads back from the new format alike.
      expect(await MemeLibraryRepository(store, media: media).load(), library);
    });

    test('quizzes: saving one quiz touches only its own media', () async {
      final store = _Store();
      final media = MemoryMediaStore();
      final repository = PersistentQuizRepository(store: store, media: media);
      await repository.save(_quiz('a', [1, 2]));
      await repository.save(_quiz('b', [3]));
      expect(media.writes, 3);
      // A renamed quiz: no media written, the other quiz stays as stored.
      await repository.save(_quiz('a', [1, 2]).copyWith(name: 'Umbenannt'));
      expect(media.writes, 3);
      // Shared media are stored once.
      await repository.save(_quiz('c', [1, 3]));
      expect(media.writes, 3);
      final quizzes = await repository.loadAll();
      expect(quizzes.map((q) => q.id), ['a', 'b', 'c']);
      expect(quizzes.first.name, 'Umbenannt');
      expect(quizzes.first, _quiz('a', [1, 2]).copyWith(name: 'Umbenannt'));
      await repository.delete('b');
      expect((await repository.loadAll()).map((q) => q.id), ['a', 'c']);
    });

    test('quizzes: an old library moves over on load', () async {
      final legacyStore = _Store();
      await PersistentQuizRepository(store: legacyStore).save(_quiz('a', [1]));
      final store = _Store()..contents = legacyStore.contents;
      final media = MemoryMediaStore();
      final repository = PersistentQuizRepository(store: store, media: media);
      final quizzes = await repository.loadAll();
      expect(quizzes.single, _quiz('a', [1]));
      expect(MediaDocuments.isIndex(store.contents!), isTrue);
      expect(media.entries, hasLength(1));
    });

    test('pool: index plus media, old pools move over', () async {
      final pool = QuestionPool([
        PoolEntry(
          question: _quiz('p', [7]).questions.single,
          addedAt: DateTime.utc(2026),
        ),
      ]);
      final legacy = MemoryQuizLibraryStore(pool.encode());
      final media = MemoryMediaStore();
      final repository = QuestionPoolRepository(legacy, media: media);
      expect(await repository.load(), pool);
      expect(MediaDocuments.isIndex(legacy.contents!), isTrue);
      expect(await repository.load(), pool);
      expect(media.entries, hasLength(1));
    });

    test('history: media are read only for a restore', () async {
      final media = MemoryMediaStore();
      final repository = QuizHistoryRepository(
        MemoryQuizLibraryStore(),
        media: media,
      );
      final quiz = _quiz('h', [21, 22]);
      await repository.update((h) => h.withVersion(quiz, DateTime.utc(2026)));
      expect(media.entries, hasLength(2));
      final history = await repository.load();
      // The loaded history only refers to its media …
      expect(history.media.values.every((a) => !a.hasData), isTrue);
      // … a restore brings the bytes.
      final restored = await repository.restoreVersion(
        history,
        history.versionsOf('h').single,
      );
      expect(restored, quiz);
      // An unchanged quiz adds no version (compared without bytes).
      final again = await repository.update(
        (h) => h.withVersion(quiz, DateTime.utc(2027)),
      );
      expect(again.versionsOf('h'), hasLength(1));
    });

    test('the sweep deletes what no library references', () async {
      final media = MemoryMediaStore();
      final store = _Store();
      final repository = PersistentQuizRepository(store: store, media: media);
      await repository.save(_quiz('a', [1]));
      await repository.save(_quiz('b', [2]));
      await repository.delete('b');
      final referenced = await repository.referencedMedia();
      final removed = await media.exclusive(() => media.sweep(referenced));
      expect(removed, 1);
      expect(media.entries.keys, referenced);
      expect((await repository.loadAll()).single, _quiz('a', [1]));
    });
  });

  test(
    'the file store keeps one file per id, never a half written one',
    () async {
      final directory = await Directory.systemTemp.createTemp('quizmo-media');
      addTearDown(() => directory.delete(recursive: true));
      final store = FileMediaStore(() async => directory);
      final asset = _asset(5);
      await store.writeAll({asset.id: asset.bytes!});
      File('${directory.path}/zz.part').writeAsBytesSync([1]);
      final fresh = FileMediaStore(() async => directory);
      expect(await fresh.listIds(), {asset.id});
      expect(await fresh.read(asset.id), asset.bytes);
      expect(File('${directory.path}/zz.part').existsSync(), isFalse);
      expect(await fresh.writeAll({asset.id: asset.bytes!}), 0);
    },
  );
}
