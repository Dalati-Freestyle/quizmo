/// The one meme library of the app (#116): editor, host, TV tab and player
/// views read and change it here, so every open view sees changes at once.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/data/device_meme_pictures.dart';
import '../../core/data/media_store.dart';
import '../../core/data/meme_import.dart';
import '../../core/data/meme_library_repository.dart';
import '../../core/models/models.dart';
import 'meme_library_store.dart';
import 'meme_server_access.dart';

/// Loads the meme library once and keeps it in memory; changes are saved and
/// announced through [library].
class MemeLibraryAccess {
  /// Creates access on [repository]. With [byId] (browsers) the views of a
  /// party load every picture on its own, see [party].
  MemeLibraryAccess(this._repository, {bool byId = kIsWeb}) : _byId = byId {
    if (_byId) {
      library.addListener(() {
        if (library.value case final loaded?) _index.value = loaded;
      });
    }
  }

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

  /// The library as the views of a party need it (#216). Where pictures are
  /// read when somebody looks (apps) it is [library]. A browser would have
  /// to read all of them into memory first, which a phone does not survive;
  /// there it knows sets and templates only, and [pictures] has the bytes.
  ValueListenable<MemeLibrary?> get party => _byId ? _index : library;

  /// Loads single pictures of [party] that come without bytes; `null` where
  /// they always have them.
  late final MemeServerAccess? pictures = _byId
      ? MemeServerAccess(DeviceMemePictures(_repository.readPicture))
      : null;

  final bool _byId;
  final ValueNotifier<MemeLibrary?> _index = ValueNotifier(null);
  Future<void>? _partyReady;

  /// Completes once [party] is loaded; always the same future (see [ready]).
  Future<void> get partyReady =>
      _byId ? _partyReady ??= loadForParty().then((_) {}) : ready;

  /// [party], loaded on first use.
  Future<MemeLibrary> loadForParty() async {
    if (!_byId) return load();
    if (_index.value case final known?) return known;
    final index = await _repository.loadIndex();
    return _index.value ??= index;
  }

  /// Whether this device has the picture [id], as far as [party] is loaded.
  bool has(String id) => switch (party.value?.images[id]) {
    final image? => image.asset.hasData || pictures != null,
    null => false,
  };

  /// Lets go of the pictures an import on a player's device left in memory;
  /// [party] stays. Does nothing where they are read when needed.
  Future<void> release() async {
    if (!_byId || library.value == null) return;
    library.value = null;
    _loading = null;
    _ready = null;
    final index = await _repository.loadIndex();
    if (library.value == null) _index.value = index;
  }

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

  /// The change being saved right now.
  Future<void>? _saving;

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
    // One after the other: a change that starts while another one is being
    // saved (a sync in the background) must not start from the old library.
    while (_saving != null) {
      await _saving;
    }
    final done = Completer<void>();
    _saving = done.future;
    final MemeLibrary next;
    try {
      next = change(await load());
      await _repository.save(next);
      library.value = next;
    } finally {
      _saving = null;
      done.complete();
    }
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
