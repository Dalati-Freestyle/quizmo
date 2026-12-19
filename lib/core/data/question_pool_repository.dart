/// Persistence of the local question pool (#4).
library;

import '../models/question_pool.dart';
import 'background.dart';
import 'media_documents.dart';
import 'media_store.dart';
import 'quiz_repository.dart';

/// Loads and saves the [QuestionPool] through a [QuizLibraryStore] of its own
/// (file or IndexedDB, separate from the quiz library).
final class QuestionPoolRepository {
  /// With [media] the pool is an index document and its media live in the
  /// media store (#125).
  QuestionPoolRepository(this._store, {MediaStore? media}) : _media = media;

  final QuizLibraryStore _store;
  final MediaStore? _media;

  /// Ids of every medium the stored index references (for the clean-up).
  Future<Set<String>> referencedMedia() => referencedMediaOf(_store);

  /// The stored pool; empty before the first save.
  Future<QuestionPool> load() async {
    final String? contents;
    try {
      contents = await _store.read();
    } on QuizRepositoryException catch (error) {
      throw QuestionPoolException(error.message);
    }
    if (contents == null || contents.trim().isEmpty) {
      return const QuestionPool();
    }
    final media = _media;
    if (media != null && MediaDocuments.isIndex(contents)) {
      return MediaDocuments.decode(contents, media, QuestionPool.decode);
    }
    final pool = await _decode(contents);
    if (media != null) {
      await backupLegacyDocument(_store);
      await save(pool);
    }
    return pool;
  }

  /// Replaces the stored pool with [pool].
  Future<void> save(QuestionPool pool) async {
    try {
      final media = _media;
      if (media == null) {
        await _store.write(await _encode(pool));
        return;
      }
      await media.exclusive(() async {
        final encoded = MediaDocuments.encode(pool.toJson);
        await media.writeAssets(encoded.media);
        await _store.write(encoded.document);
      });
    } on QuizRepositoryException catch (error) {
      throw QuestionPoolException(error.message);
    }
  }

  // Static, so the closures capture nothing but their argument.
  static Future<QuestionPool> _decode(String contents) =>
      runInBackground(() => QuestionPool.decode(contents));

  static Future<String> _encode(QuestionPool pool) =>
      runInBackground(pool.encode);
}

/// Keeps the pool in memory (tests, unsupported platforms).
final class MemoryQuizLibraryStore implements QuizLibraryStore {
  MemoryQuizLibraryStore([this.contents]);
  String? contents;

  @override
  Future<String?> read() async => contents;

  @override
  Future<void> write(String contents) async => this.contents = contents;
}
