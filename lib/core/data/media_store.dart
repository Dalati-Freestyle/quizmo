/// One store for the media of every local library (#125): quiz library,
/// question pool, version history and meme library keep small index
/// documents, the bytes of every picture, sound and video live here once,
/// unchanged and named by their SHA-256 id.
///
/// * Content addressed: a write with a known id does nothing (same id, same
///   bytes), so saving a library only writes what is new.
/// * Shared: a quiz, its pool copy and its versions point to the same bytes;
///   reads share one list in memory through a weak cache.
/// * Ordered: saves and the clean-up ([sweep]) never overlap, so a sweep can
///   never delete bytes whose index is being written ([exclusive]).
///
/// Implementations: [MemoryMediaStore] (tests), `FileMediaStore`
/// (`media_store_io.dart`, a folder per platform) and the IndexedDB store of
/// the browser (`presentation/common/indexed_db_media_store.dart`).
library;

import 'dart:async';
import 'dart:typed_data';

import 'import_progress.dart';

/// Bytes of media by id.
abstract base class MediaStore {
  MediaStore();

  final _cache = <String, WeakReference<Uint8List>>{};

  /// The end of the work queued in [exclusive]; `null` when nothing runs
  /// (no finished future is kept: it could belong to another zone).
  Future<void>? _queue;

  /// Reads the bytes of [id] from the medium; `null` when unknown.
  Future<Uint8List?> readRaw(String id);

  /// Writes [bytes] under [id]; never called for a known id.
  Future<void> writeRaw(String id, Uint8List bytes);

  /// Every stored id.
  Future<Set<String>> listIds();

  /// Removes [id] from the medium.
  Future<void> deleteRaw(String id);

  Set<String>? _known;

  Future<Set<String>> _ids() async => _known ??= await listIds();

  /// Whether [id] is stored.
  Future<bool> contains(String id) async => (await _ids()).contains(id);

  /// The bytes of [id], shared with every other reader while somebody holds
  /// them; `null` when the store does not know [id].
  Future<Uint8List?> read(String id) async {
    final cached = _cache[id]?.target;
    if (cached != null) return cached;
    final bytes = await readRaw(id);
    if (bytes != null) _cache[id] = WeakReference(bytes);
    return bytes;
  }

  /// The bytes of every id in [ids] that is stored, [parallel] at a time.
  Future<Map<String, Uint8List>> readAll(
    Iterable<String> ids, {
    int parallel = 8,
    void Function(int done, int total)? onProgress,
  }) async {
    final wanted = ids.toSet().toList();
    final result = <String, Uint8List>{};
    var next = 0;
    var done = 0;
    Future<void> worker() async {
      while (next < wanted.length) {
        final id = wanted[next++];
        final bytes = await read(id);
        if (bytes != null) result[id] = bytes;
        onProgress?.call(++done, wanted.length);
      }
    }

    await Future.wait([for (var i = 0; i < parallel; i++) worker()]);
    return result;
  }

  /// Stores every entry of [media] that is not stored yet; returns how many
  /// were new.
  Future<int> writeAll(
    Map<String, Uint8List> media, {
    void Function(int done, int total)? onProgress,
  }) async {
    final known = await _ids();
    final fresh = [
      for (final entry in media.entries)
        if (!known.contains(entry.key)) entry,
    ];
    var done = 0;
    for (final entry in fresh) {
      await writeRaw(entry.key, entry.value);
      known.add(entry.key);
      _cache[entry.key] = WeakReference(entry.value);
      // Not inside the call: without a listener `?.` skips its arguments too.
      done++;
      onProgress?.call(done, fresh.length);
      Progress.report(
        ProgressStep(
          'Medien werden gespeichert',
          done: done,
          total: fresh.length,
        ),
      );
    }
    return fresh.length;
  }

  /// Runs [work] alone: saves of the libraries and [sweep] queue up here.
  Future<R> exclusive<R>(Future<R> Function() work) async {
    final previous = _queue;
    final done = Completer<void>();
    final mine = done.future;
    _queue = mine;
    try {
      if (previous != null) await previous;
      return await work();
    } finally {
      done.complete();
      if (identical(_queue, mine)) _queue = null;
    }
  }

  /// Deletes every stored id that is not in [referenced] (call inside
  /// [exclusive], with the references of every library); returns how many.
  Future<int> sweep(Set<String> referenced) async {
    final known = await _ids();
    final orphans = known.difference(referenced).toList();
    for (final id in orphans) {
      await deleteRaw(id);
      known.remove(id);
      _cache.remove(id);
    }
    return orphans.length;
  }
}

/// Media in memory (tests, platforms without storage).
final class MemoryMediaStore extends MediaStore {
  MemoryMediaStore();

  final Map<String, Uint8List> entries = {};

  /// How often [writeRaw] ran (tests check that saves only write new media).
  int writes = 0;

  @override
  Future<Uint8List?> readRaw(String id) async => entries[id];

  @override
  Future<void> writeRaw(String id, Uint8List bytes) async {
    writes++;
    entries[id] = bytes;
  }

  @override
  Future<Set<String>> listIds() async => entries.keys.toSet();

  @override
  Future<void> deleteRaw(String id) async => entries.remove(id);
}
