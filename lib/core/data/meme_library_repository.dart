/// Persists the meme library (#116) as one document in its own store
/// (file `meme-library/`, IndexedDB `quizmo-meme-library`).
library;

import '../models/models.dart';
import 'background.dart';
import 'quiz_repository.dart';

/// Loads and saves the [MemeLibrary] of this device.
final class MemeLibraryRepository {
  /// Creates the repository on [store].
  MemeLibraryRepository(this._store);

  /// A repository in memory (tests, platforms without storage).
  factory MemeLibraryRepository.memory() =>
      MemeLibraryRepository(_MemoryStore());

  final QuizLibraryStore _store;

  /// The stored library; empty before the first save.
  Future<MemeLibrary> load() async {
    final contents = await _store.read();
    if (contents == null || contents.trim().isEmpty) return const MemeLibrary();
    return _decode(contents);
  }

  /// Replaces the stored library with [library].
  Future<void> save(MemeLibrary library) async =>
      _store.write(await _encode(library));

  // Static, so the closures capture nothing but their argument.
  static Future<MemeLibrary> _decode(String contents) =>
      runInBackground(() => MemeLibrary.decode(contents));

  static Future<String> _encode(MemeLibrary library) =>
      runInBackground(library.encode);
}

final class _MemoryStore implements QuizLibraryStore {
  String? _contents;

  @override
  Future<String?> read() async => _contents;

  @override
  Future<void> write(String contents) async => _contents = contents;
}
