/// Persists the meme library (#116) in its own store (file `meme-library/`,
/// IndexedDB `quizmo-meme-library`): since #125 a small index document, the
/// pictures in the shared [MediaStore]. An old document with embedded
/// pictures is moved over on first load.
library;

import 'dart:typed_data';

import '../models/models.dart';
import 'background.dart';
import 'media_documents.dart';
import 'media_store.dart';
import 'quiz_repository.dart';

/// Loads and saves the [MemeLibrary] of this device.
final class MemeLibraryRepository {
  /// Creates the repository on [store]; with [media] the pictures live in
  /// the media store, without (tests, old callers) inside the document.
  MemeLibraryRepository(this._store, {MediaStore? media}) : _media = media;

  /// A repository in memory (tests, platforms without storage).
  factory MemeLibraryRepository.memory() =>
      MemeLibraryRepository(_MemoryStore(), media: MemoryMediaStore());

  final QuizLibraryStore _store;
  final MediaStore? _media;

  /// The stored library; empty before the first save.
  Future<MemeLibrary> load({
    void Function(int done, int total)? onProgress,
  }) async {
    final contents = await _store.read();
    if (contents == null || contents.trim().isEmpty) return const MemeLibrary();
    final media = _media;
    if (media != null && MediaDocuments.isIndex(contents)) {
      return MediaDocuments.decode(
        contents,
        media,
        MemeLibrary.decode,
        onProgress: onProgress,
        // Thousands of GIFs are more than a phone has memory for.
        onDemand: true,
      );
    }
    final library = await _decode(contents);
    if (media != null) {
      // First start with the media store: move the pictures over. The old
      // document stays as a backup next to the index.
      await backupLegacyDocument(_store);
      await save(library);
      // From the store again, so the pictures leave the memory.
      if (await _store.read() case final index?
          when MediaDocuments.isIndex(index)) {
        return MediaDocuments.decode(
          index,
          media,
          MemeLibrary.decode,
          onDemand: true,
        );
      }
    }
    return library;
  }

  /// The library without the bytes of its pictures ([readPicture] has them):
  /// enough to know the sets and templates, and light for a browser, where
  /// [load] reads every picture into memory (#216).
  Future<MemeLibrary> loadIndex() async {
    var contents = await _store.read();
    if (contents == null || contents.trim().isEmpty) return const MemeLibrary();
    if (_media == null) return _decode(contents);
    if (!MediaDocuments.isIndex(contents)) {
      // An old document: moves its pictures over first.
      final library = await load();
      contents = await _store.read();
      if (contents == null || !MediaDocuments.isIndex(contents)) return library;
    }
    return MemeLibrary.decode(contents);
  }

  /// The bytes of the picture [id]; `null` when this device lacks them.
  Future<Uint8List?> readPicture(String id) async => _media?.read(id);

  /// A place on the storage for an import (see [MediaStore.createStaging]).
  Future<MediaStaging?> createStaging() async => _media?.createStaging();

  /// Replaces the stored library with [library]: only pictures the store
  /// does not know yet are written, then the index.
  Future<void> save(MemeLibrary library) async {
    final media = _media;
    if (media == null) return _store.write(await _encode(library));
    await media.exclusive(() async {
      final encoded = MediaDocuments.encode(library.toJson);
      await media.writeAssets(encoded.media);
      await _store.write(encoded.document);
    });
  }

  /// Ids of every picture the stored index references (for the clean-up).
  Future<Set<String>> referencedMedia() => referencedMediaOf(_store);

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
