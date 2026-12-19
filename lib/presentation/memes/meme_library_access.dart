/// The one meme library of the app (#116): editor, host, TV tab and player
/// views read and change it here, so every open view sees changes at once.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/data/media_store.dart';
import '../../core/data/meme_import.dart';
import '../../core/data/meme_library_repository.dart';
import '../../core/models/models.dart';
import 'meme_library_store.dart';

/// Loads the meme library once and keeps it in memory; changes are saved and
/// announced through [library].
class MemeLibraryAccess {
  /// Creates access on [repository].
  MemeLibraryAccess(this._repository);

  /// The access of this app.
  static MemeLibraryAccess instance = MemeLibraryAccess(
    createMemeLibraryRepository(),
  );

  /// Replaces [instance] (tests).
  @visibleForTesting
  static void use(MemeLibraryAccess access) => instance = access;

  final MemeLibraryRepository _repository;

  /// The library; `null` until it is loaded.
  final ValueNotifier<MemeLibrary?> library = ValueNotifier(null);

  Future<MemeLibrary>? _loading;
  Future<void>? _ready;

  /// Completes once the library is loaded; always the same future, so
  /// builders that wait for it never start over (and never reset their
  /// subtree, e.g. a scroll position).
  Future<void> get ready => _ready ??= load();

  /// The library, loaded on first use.
  Future<MemeLibrary> load() async {
    if (library.value case final loaded?) return loaded;
    final loaded = await (_loading ??= _repository.load());
    library.value ??= loaded;
    return library.value!;
  }

  /// A place on the storage for an import, `null` in browsers.
  Future<MediaStaging?> createStaging() => _repository.createStaging();

  /// Changes and saves the library. [quizzes] (the quiz library) lets local
  /// Meme-Party quizzes follow set versions ([follow] decides how); it
  /// receives every quiz that changed.
  Future<MemeLibrary> update(
    MemeLibrary Function(MemeLibrary library) change, {
    Future<void> Function(List<Quiz> changed)? followQuizzes,
    List<Quiz> quizzes = const [],
    Quiz Function(Quiz quiz, MemeLibrary library) follow =
        withCurrentSetVersions,
  }) async {
    final next = change(await load());
    await _repository.save(next);
    library.value = next;
    if (followQuizzes != null) {
      final changed = [
        for (final quiz in quizzes)
          if (follow(quiz, next) case final updated
              when !identical(updated, quiz))
            updated,
      ];
      if (changed.isNotEmpty) await followQuizzes(changed);
    }
    return next;
  }
}
