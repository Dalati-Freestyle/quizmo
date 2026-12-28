/// Where the clean up of the meme library stands (#200), kept on the device
/// after every decision, so thousands of templates can be sorted in several
/// sittings. A small document of its own: the library is only written when
/// the decisions are applied.
library;

import 'dart:convert';

import '../engine/meme_cleanup.dart';
import '../models/json.dart';
import '../models/meme.dart';
import 'quiz_repository.dart';

/// Loads and saves the running clean up.
final class MemeCleanupProgress {
  /// Keeps the progress in [_store].
  MemeCleanupProgress(this._store);

  final QuizLibraryStore _store;

  /// The clean up to write next; its state is read when the write starts, so
  /// quick decisions share one write.
  MemeCleanup? _next;
  bool _waiting = false;
  Future<void>? _writing;

  /// Whether the last write failed: leaving would lose the decisions.
  bool get failed => _failed;
  bool _failed = false;

  /// The clean up to go on with in [library]; `null` when there is none, or
  /// when what is stored cannot be read (then a new one starts).
  Future<MemeCleanup?> load(MemeLibrary library) async {
    await flush();
    try {
      final contents = await _store.read();
      if (contents == null || contents.isEmpty) return null;
      final json = jsonDecode(contents);
      return json is JsonMap ? MemeCleanup.resume(library, json) : null;
    } on Exception {
      return null;
    }
  }

  /// The stored clean up as it is (a sync, #223), or `null`.
  Future<JsonMap?> stored() async {
    await flush();
    try {
      final contents = await _store.read();
      if (contents == null || contents.isEmpty) return null;
      final json = jsonDecode(contents);
      return json is JsonMap ? json : null;
    } on Exception {
      return null;
    }
  }

  /// Replaces the stored clean up by [json].
  Future<void> replace(JsonMap? json) async {
    await flush();
    await _store.write(json == null ? '' : jsonEncode(json));
  }

  /// Remembers [cleanup] as it stands; `null` forgets the progress.
  void save(MemeCleanup? cleanup) {
    _next = cleanup;
    _waiting = true;
    _writing ??= _write().whenComplete(() => _writing = null);
  }

  /// Completes once everything is written.
  Future<void> flush() => _writing ?? Future.value();

  Future<void> _write() async {
    while (_waiting) {
      _waiting = false;
      final cleanup = _next;
      try {
        await _store.write(cleanup == null ? '' : jsonEncode(cleanup.toJson()));
        _failed = false;
      } on Exception {
        _failed = true;
      }
    }
  }
}
