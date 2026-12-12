/// Persistence of the local question pool (#4).
library;

import '../models/question_pool.dart';
import 'background.dart';
import 'quiz_repository.dart';

/// Loads and saves the [QuestionPool] through a [QuizLibraryStore] of its own
/// (file or IndexedDB, separate from the quiz library).
final class QuestionPoolRepository {
  QuestionPoolRepository(this._store);

  final QuizLibraryStore _store;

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
    return _decode(contents);
  }

  /// Replaces the stored pool with [pool].
  Future<void> save(QuestionPool pool) async {
    try {
      await _store.write(await _encode(pool));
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
