/// Reads the whole library of this device and takes another one over (#222,
/// #223, #224). Nothing changes before every medium is here and checked and
/// every difference is decided; a failure while saving is taken back.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:shared_preferences/shared_preferences.dart';

import '../../backend/handover/handover_platform.dart';
import '../../core/data/background.dart';
import '../../core/data/import_progress.dart';
import '../../core/data/media_store.dart';
import '../../core/data/meme_cleanup_progress.dart';
import '../../core/data/question_pool_repository.dart';
import '../../core/data/quiz_history.dart';
import '../../core/data/quiz_repository.dart';
import '../../core/library/library_document.dart';
import '../../core/library/library_files.dart';
import '../../core/library/library_media.dart';
import '../../core/library/library_sync.dart';
import '../../core/models/models.dart';
import '../common/media_store_access.dart';
import '../memes/meme_library_access.dart';
import '../memes/meme_library_store.dart';
import '../quizmaster/editor/quiz_history_access.dart';
import '../quizmaster/editor/quiz_library_repository.dart';
import '../quizmaster/pool/question_pool_store.dart';

/// Largest library file a browser writes or reads: it holds the file and its
/// media in memory.
const int libraryBrowserLimit = 500 * 1024 * 1024;

/// The library changed while somebody decided: there are new differences.
final class LibraryChangedException implements Exception {
  const LibraryChangedException();

  @override
  String toString() =>
      'Deine Bibliothek hat sich inzwischen geändert. Bitte sieh dir die Unterschiede noch einmal an.';
}

/// The id and the name of this device for a sync: random, kept on the device.
abstract final class SyncDevice {
  static const _idKey = 'library.deviceId';
  static const _nameKey = 'library.deviceName';

  static Future<LibraryDevice> load() async {
    final store = await SharedPreferences.getInstance();
    var id = store.getString(_idKey);
    if (id == null) {
      final random = math.Random.secure();
      id = [
        for (var i = 0; i < 16; i++)
          random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ].join();
      await store.setString(_idKey, id);
    }
    return LibraryDevice(
      id: id,
      name:
          store.getString(_nameKey) ??
          (kIsWeb ? 'Browser' : handoverDeviceName()),
    );
  }

  static Future<void> rename(String name) async {
    final store = await SharedPreferences.getInstance();
    if (name.trim().isEmpty) {
      await store.remove(_nameKey);
    } else {
      await store.setString(_nameKey, name.trim());
    }
  }
}

/// The libraries of this device together.
final class LibrarySyncService {
  /// Works on the given stores (tests); [LibrarySyncService.device] on the
  /// ones of this device.
  LibrarySyncService({
    required this.quizzes,
    required this.history,
    required this.memes,
    required this.pool,
    required this.cleanup,
    required this.media,
    required this.self,
    this.now = DateTime.now,
  });

  static Future<LibrarySyncService> device({
    QuizRepository? quizzes,
    QuizHistoryRepository? history,
  }) async => LibrarySyncService(
    quizzes: quizzes ?? createQuizRepository(),
    history: history ?? historyFor(quizzes),
    memes: MemeLibraryAccess.instance,
    pool: createQuestionPoolRepository(),
    cleanup: createMemeCleanupProgress(),
    media: sharedMediaStore,
    self: await SyncDevice.load(),
  );

  final QuizRepository quizzes;
  final QuizHistoryRepository history;
  final MemeLibraryAccess memes;
  final QuestionPoolRepository pool;
  final MemeCleanupProgress cleanup;
  final MediaStore media;
  final LibraryDevice self;
  final DateTime Function() now;

  static int _ids = 0;
  static String _newId() =>
      '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-${_ids++}';

  /// Everything this device holds. The pool knows every quiz question, as if
  /// it had been opened.
  Future<LibraryContents> load() async {
    final all = await quizzes.loadAll();
    return LibraryContents(
      quizzes: all,
      memes: await memes.load(),
      pool: (await pool.load())
          .syncFrom(all, createId: _newId, now: now().toUtc())
          .pool,
      cleanup: await cleanup.stored(),
    );
  }

  /// The document of [contents] for another device or a file.
  Future<LibraryDocument> document(LibraryContents contents) async {
    final assets = <String, MediaAsset>{};
    MediaAsset.collectInto(
      (asset) => assets[asset.id] = asset,
      contents.toJson,
    );
    // Thousands of files are asked for their size away from the UI.
    final sizes = await computeInBackground(_sizes, {
      for (final asset in assets.values) asset.id: ?asset.source,
    });
    return LibraryDocument.of(
      contents,
      device: self,
      createdAt: now().toUtc(),
      lengthOf: (asset) =>
          asset.source == null ? asset.bytes?.length : sizes[asset.id],
    );
  }

  /// The media of [document] this device does not have yet.
  Future<List<LibraryMedium>> missing(LibraryDocument document) async => [
    for (final medium in document.media)
      if (!await media.contains(medium.id)) medium,
  ];

  /// What taking [document] over would do.
  Future<LibrarySyncPlan> plan(LibraryDocument document) async =>
      planLibrarySync(await load(), document.contents());

  /// Takes [document] over. [read] brings the media this device lacks;
  /// [cancelled] is asked between two batches, so a cancelled sync leaves the
  /// library as it was.
  Future<LibrarySyncResult> take(
    LibraryDocument document, {
    required LibraryMediaReader read,
    required LibrarySyncMode mode,
    Map<String, SyncSide> choices = const {},
    bool Function()? cancelled,
  }) async {
    final staging = await media.createStaging();
    try {
      final wanted = await missing(document);
      final total = wanted.fold(0, (sum, medium) => sum + medium.bytes);
      final fetched = <String, MediaAsset>{};
      var done = 0;
      for (final batch in libraryBatches(wanted)) {
        if (cancelled?.call() ?? false) throw const LibrarySyncCancelled();
        final bytes = await read(batch);
        for (final asset in await computeInBackground(keepLibraryMedia, (
          media: batch,
          bytes: bytes,
          staging: staging,
        ))) {
          fetched[asset.id] = asset;
        }
        done += batch.fold(0, (sum, medium) => sum + medium.bytes);
        // In megabytes: the number of files says little about the time left.
        Progress.report(
          ProgressStep(
            'Bilder, Töne und Videos werden übertragen (MB)',
            done: done ~/ (1024 * 1024),
            total: math.max(1, (total / (1024 * 1024)).ceil()),
          ),
        );
      }
      if (cancelled?.call() ?? false) throw const LibrarySyncCancelled();
      Progress.report(const ProgressStep('Bibliothek wird gespeichert'));
      final incoming = await _withMedia(document, fetched);
      // Looked at again: the library may have changed while somebody decided.
      final local = await load();
      final plan = planLibrarySync(local, incoming);
      if (mode == LibrarySyncMode.merge && plan.open(choices).isNotEmpty) {
        throw const LibraryChangedException();
      }
      final result = applyLibrarySync(
        local,
        incoming,
        plan,
        mode: mode,
        choices: choices,
        self: self.id,
        now: now().toUtc(),
        createId: _newId,
      );
      await _save(local, result);
      return result;
    } finally {
      // What was saved has moved into the store.
      await staging?.dispose();
    }
  }

  /// The contents of [document] with their media: from the files put aside
  /// and the store in the apps, from memory elsewhere.
  Future<LibraryContents> _withMedia(
    LibraryDocument document,
    Map<String, MediaAsset> fetched,
  ) async {
    final known = [
      for (final medium in document.media)
        if (!fetched.containsKey(medium.id)) medium.id,
    ];
    if (await media.sourcesOf(known) case final sources?) {
      return MediaAsset.sourceFrom(
        (id) => fetched[id]?.source ?? sources[id],
        () => document.contents(withMedia: true),
      );
    }
    final bytes = await media.readAll(known);
    return MediaAsset.provideFrom(
      (id) => fetched[id]?.bytes ?? bytes[id],
      () => document.contents(withMedia: true),
    );
  }

  Future<void> _save(LibraryContents local, LibrarySyncResult result) async {
    final at = now().toUtc();
    final undo = <Future<void> Function()>[];
    try {
      if (result.replaced.isNotEmpty) {
        // Before anything is replaced: the old version can be restored.
        await history.update(
          (history) => result.replaced.fold(
            history,
            (history, quiz) => history.withVersion(quiz, at),
          ),
        );
      }
      undo.add(() => memes.update((_) => local.memes));
      await memes.update((_) => result.memes);
      final known = {for (final quiz in local.quizzes) quiz.id: quiz};
      undo.add(() async {
        await quizzes.saveAll([
          for (final quiz in result.quizzes) ?known[quiz.id],
        ]);
        for (final quiz in result.quizzes) {
          if (!known.containsKey(quiz.id)) await quizzes.delete(quiz.id);
        }
      });
      await quizzes.saveAll(result.quizzes);
      undo.add(() => pool.save(local.pool));
      await pool.save(result.pool);
      undo.add(() => cleanup.replace(local.cleanup));
      await cleanup.replace(result.cleanup);
    } on Object {
      for (final step in undo.reversed) {
        try {
          await step();
        } on Object {
          // The next step may still work.
        }
      }
      rethrow;
    }
    if (result.quizzes.isNotEmpty) {
      await history.update(
        (history) => result.quizzes.fold(
          history,
          (history, quiz) => history.withVersion(quiz, at),
        ),
      );
    }
  }
}

/// The person stopped the sync; nothing was taken.
final class LibrarySyncCancelled implements Exception {
  const LibrarySyncCancelled();

  @override
  String toString() => 'Abgebrochen. Es wurde nichts übernommen.';
}

Map<String, int> _sizes(Map<String, MediaSource> sources) => {
  for (final entry in sources.entries) entry.key: ?entry.value.lengthSync(),
};

/// A library file in memory, for browsers.
Uint8List libraryFileBytes(LibraryDocument document) {
  final result = BytesBuilder(copy: false)
    ..add(LibraryContainer.start(document));
  for (final medium in document.media) {
    result.add(document.assets[medium.id]!.bytes!);
  }
  return result.takeBytes();
}

/// Writes the file of [document] to [path] in the background (apps).
Future<void> writeLibraryTo(String path, LibraryDocument document) =>
    computeInBackground(writeLibraryFile, (
      path: path,
      start: LibraryContainer.start(document),
      media: [for (final medium in document.media) document.assets[medium.id]!],
    ));
