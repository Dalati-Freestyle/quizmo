/// Keeps the meme sets somebody chose in step with the own server, in the
/// background of the installed app. What has to happen decides
/// `core/data/meme_set_sync.dart`; here it is done, and the views learn how
/// it stands.
library;

import 'dart:async';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/data/background.dart';
import '../../core/data/media_store.dart';
import '../../core/data/meme_import.dart';
import '../../core/data/meme_set_sync.dart';
import '../../core/models/models.dart';
import '../../core/net/meme_library_writer.dart';
import '../../core/net/meme_server_store.dart';
import 'meme_library_access.dart';
import 'meme_library_store.dart';
import 'meme_server_access.dart';
import 'server_library/server_library.dart';

/// What the sync of a set is doing.
enum MemeSyncPhase {
  /// Nothing to do, as far as this device knows.
  current,

  /// Comparing, loading or sending.
  working,

  /// Pictures wait for a connection that costs nothing, or for a yes.
  waiting,

  /// It did not work ([MemeSyncStatus.problem]); tried again later.
  failed,

  /// The server does not have the set any more.
  gone,
}

/// How the sync of one set stands.
@immutable
final class MemeSyncStatus {
  /// Creates the status.
  const MemeSyncStatus({
    this.phase = MemeSyncPhase.current,
    this.done = 0,
    this.total = 0,
    this.waiting = 0,
    this.unsent = 0,
    this.problem,
  });

  final MemeSyncPhase phase;

  /// Pictures loaded or sent so far, and all of them; 0 while comparing.
  final int done, total;

  /// Pictures that wait ([MemeSyncPhase.waiting]).
  final int waiting;

  /// Templates of this device that cannot go to the server, because it has
  /// no write token.
  final int unsent;

  /// What went wrong (a German key).
  final String? problem;
}

/// Whether the connection of this device costs its owner data.
Future<bool> isMeteredConnection() async {
  if (defaultTargetPlatform
      case TargetPlatform.windows ||
          TargetPlatform.macOS ||
          TargetPlatform.linux) {
    return false;
  }
  try {
    const channel = MethodChannel('quizmo/system');
    return await channel.invokeMethod<bool>('isMetered') ?? true;
  } on Object {
    return true;
  }
}

/// The sync of the meme sets of this device.
class MemeSetSync {
  /// Creates the sync on [repository].
  MemeSetSync(
    this._repository, {
    Future<MemeLibraryWriter?> Function() openWriter = openLibraryWriter,
    Future<bool> Function() isMetered = isMeteredConnection,
    this.delay = const Duration(seconds: 2),
  }) : _openWriter = openWriter,
       _isMetered = isMetered;

  /// The sync of this app.
  static MemeSetSync instance = MemeSetSync(createMemeSyncRepository());

  /// Replaces [instance] (tests).
  @visibleForTesting
  static void use(MemeSetSync sync) => instance = sync;

  /// Whether this device can keep sets in step. A browser plays the sets of
  /// its server directly and cannot change them.
  static bool get supported => !kIsWeb;

  final MemeSyncRepository _repository;
  final Future<MemeLibraryWriter?> Function() _openWriter;
  final Future<bool> Function() _isMetered;

  /// How long changes are collected before a sync starts.
  final Duration delay;

  /// How every set that is kept in step stands, by set id.
  final ValueNotifier<Map<String, MemeSyncStatus>> status = ValueNotifier(
    const {},
  );

  Map<String, MemeSyncBase> _bases = {};
  Future<void>? _started;
  Timer? _timer;
  bool _running = false;
  bool _again = false;
  bool _paused = false;
  bool _closed = false;
  AppLifecycleListener? _lifecycle;

  /// Sets whose pictures may be loaded on a connection that costs data.
  final _allowed = <String>{};

  /// Pictures per write of the library.
  static const _batch = 100;

  /// Pictures loaded at the same time.
  static const _lanes = 4;

  /// Whether the set [id] is kept in step.
  bool isOn(String id) => _bases.containsKey(id);

  /// Templates that left the set [id] on this device and are still on the
  /// server: the person decides for everybody ([deleteForAll],
  /// [bringBack]).
  Set<String> removedHere(String id, MemeLibrary library) {
    final here = library.sets[id]?.imageIds.toSet();
    return {
      if (here != null)
        for (final known in _bases[id]?.templates.keys ?? const <String>[])
          if (!here.contains(known)) known,
    };
  }

  /// Reads which sets are kept in step and starts with them. The same future
  /// every time.
  Future<void> start() => _started ??= () async {
    if (!supported) return;
    _bases = await _repository.load();
    if (_closed) return;
    status.value = {for (final id in _bases.keys) id: const MemeSyncStatus()};
    MemeServerAccess.instance.catalog.addListener(_schedule);
    MemeLibraryAccess.instance.library.addListener(_schedule);
    _lifecycle = AppLifecycleListener(onResume: refresh);
    refresh();
  }();

  /// Asks the server for its sets when something is kept in step; a sync
  /// follows when they changed.
  void refresh() {
    if (_bases.isEmpty) return;
    MemeServerAccess.instance.loadCatalog().ignore();
    _schedule();
  }

  /// Rests while this device hosts a game: that one needs the connection and
  /// the storage.
  set paused(bool value) {
    if (_paused == value) return;
    _paused = value;
    if (!value) _schedule();
  }

  /// Ends the sync (tests).
  @visibleForTesting
  void close() {
    _closed = true;
    _timer?.cancel();
    _lifecycle?.dispose();
    _lifecycle = null;
    MemeServerAccess.instance.catalog.removeListener(_schedule);
    MemeLibraryAccess.instance.library.removeListener(_schedule);
  }

  void _schedule() {
    if (_bases.isEmpty || _paused || _closed) return;
    _timer?.cancel();
    _timer = Timer(delay, () => unawaited(_run()));
  }

  void _say(String id, MemeSyncStatus value) {
    if (isOn(id)) status.value = {...status.value, id: value};
  }

  Future<void> _save() => _repository.save({..._bases});

  /// How many templates of the set [setId] the set [server] lacks.
  Future<int> countOnlyHere(String setId, MemeServerSetInfo server) async {
    final (_, content) = await _load(server.id);
    final library = await MemeLibraryAccess.instance.load();
    return _onlyHere(library, setId, content).length;
  }

  static Set<String> _onlyHere(
    MemeLibrary library,
    String setId,
    MemeServerSet server,
  ) {
    final there = {for (final image in server.images) image.id};
    return {
      for (final id in library.sets[setId]?.imageIds ?? const <String>[])
        if (!there.contains(id)) id,
    };
  }

  /// The set [id] of the server as it is now.
  Future<(MemeServerSetInfo, MemeServerSet)> _load(String id) async {
    final access = MemeServerAccess.instance;
    final store = await access.ready();
    final info = access.info(id);
    if (store == null || info == null) {
      throw const MemeServerException('Der Server hat dieses Set nicht.');
    }
    return (info, await store.loadSet(id));
  }

  /// Keeps the set [setId] in step with [server] from now on. Names, text
  /// boxes and removed templates are right when this completes; pictures
  /// follow in the background. With [dropOnlyHere] templates the server
  /// lacks leave the set first, otherwise they are uploaded.
  ///
  /// A set with another id than [server] becomes the same set; [quizzes]
  /// that play it follow through [followQuizzes]. Throws a
  /// [MemeServerException] when the server does not deliver; then nothing
  /// changed.
  Future<void> enable(
    String setId,
    MemeServerSetInfo server, {
    bool dropOnlyHere = false,
    List<Quiz> quizzes = const [],
    Future<void> Function(List<Quiz> changed)? followQuizzes,
  }) async {
    await start();
    final id = server.id;
    final (info, content) = await _load(id);
    await MemeLibraryAccess.instance.update(
      (library) {
        var next = library.relinkSet(setId, id);
        if (!next.sets.containsKey(id)) return library;
        if (dropOnlyHere) {
          next = next.removeFromSet(id, _onlyHere(next, id, content));
        }
        const none = MemeSyncBase();
        final (result, base) = MemeSyncPlan.of(
          next,
          id,
          content,
          none,
        ).apply(next, id, content, info.hash, none);
        _bases[id] = base;
        return result;
      },
      quizzes: quizzes,
      followQuizzes: followQuizzes,
      follow: (quiz, library) => switch (library.sets[id]) {
        final set? => withCurrentSetVersions(
          setId == id ? quiz : withMergedSets(quiz, {setId}, set.ref),
          library,
        ),
        null => quiz,
      },
    );
    _say(id, const MemeSyncStatus(phase: MemeSyncPhase.working));
    await _save();
    _schedule();
  }

  /// Stops keeping the set [id] in step; it stays as it is.
  Future<void> disable(String id) async {
    if (_bases.remove(id) == null) return;
    status.value = {...status.value}..remove(id);
    await _save();
  }

  /// Brings the set [id] in step right now. With [allowData] its pictures
  /// are loaded on any connection.
  Future<void> syncNow(String id, {bool allowData = false}) async {
    if (allowData) _allowed.add(id);
    _say(id, const MemeSyncStatus(phase: MemeSyncPhase.working));
    await MemeServerAccess.instance.loadCatalog(refresh: true);
    _timer?.cancel();
    await _run();
  }

  /// Whether this device may change the sets of the server.
  Future<bool> mayWrite() async {
    final writer = await _openWriter();
    writer?.close();
    return writer != null;
  }

  /// Takes the templates [ids] out of the set [id] on the server. Throws a
  /// [MemeServerException] when that fails.
  Future<void> deleteForAll(String id, Set<String> ids) async {
    final writer = await _openWriter();
    if (writer == null) {
      throw const MemeServerException(
        'Dafür fehlt auf diesem Gerät ein Schreib-Token.',
      );
    }
    try {
      await writer.removeTemplates(id, ids);
    } finally {
      writer.close();
    }
    await MemeServerAccess.instance.loadCatalog(refresh: true);
  }

  /// Brings the removed templates [ids] of the set [id] back to this device.
  Future<void> bringBack(String id, Set<String> ids) async {
    final base = _bases[id];
    if (base == null) return;
    _bases[id] = base.copyWith(
      templates: {
        for (final entry in base.templates.entries)
          if (!ids.contains(entry.key)) entry.key: entry.value,
      },
    );
    _allowed.add(id);
    await _save();
    await _run();
  }

  Future<void> _run() async {
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    try {
      do {
        _again = false;
        for (final id in [..._bases.keys]) {
          if (_paused || _closed) return;
          try {
            await _sync(id);
          } on MemeServerException catch (error) {
            _say(
              id,
              MemeSyncStatus(
                phase: MemeSyncPhase.failed,
                problem: error.message,
              ),
            );
          } on Object {
            _say(
              id,
              const MemeSyncStatus(
                phase: MemeSyncPhase.failed,
                problem: 'Das hat nicht geklappt.',
              ),
            );
          }
        }
      } while (_again);
    } finally {
      _running = false;
    }
  }

  Future<void> _sync(String id) async {
    final access = MemeServerAccess.instance;
    final memes = MemeLibraryAccess.instance;
    var library = await memes.load();
    if (!library.sets.containsKey(id)) {
      // In the trash it may come back; a deleted set is forgotten.
      if (!library.trashedSets.any((set) => set.id == id)) await disable(id);
      return;
    }
    await access.loadCatalog();
    if (access.problem.value case final problem?) {
      throw MemeServerException(problem);
    }
    if (access.store == null) {
      throw const MemeServerException('Kein Server mit Meme-Sets.');
    }
    if (access.info(id) == null) {
      _say(id, const MemeSyncStatus(phase: MemeSyncPhase.gone));
      return;
    }

    bool stopped() => _paused || _closed || !isOn(id);
    final free = _allowed.contains(id) || !await _isMetered();
    String? problem;
    var unsent = 0;
    // Once more after sending: the server's answer counts.
    for (var round = 0; ; round++) {
      final info = access.info(id);
      final base = _bases[id];
      if (info == null || base == null || stopped()) return;
      if (base.hash == info.hash &&
          library.sets[id]?.versionId == info.versionId &&
          memeSetUnchanged(library, id, base)) {
        _say(id, const MemeSyncStatus());
        return;
      }
      _say(id, const MemeSyncStatus(phase: MemeSyncPhase.working));
      final (fresh, server) = await _load(id);
      late MemeSyncPlan plan;
      var there = false;
      library = await memes.update((library) {
        final base = _bases[id];
        there = base != null && library.sets.containsKey(id);
        if (!there) return library;
        plan = MemeSyncPlan.of(library, id, server, base!);
        final (next, common) = plan.apply(
          library,
          id,
          server,
          fresh.hash,
          base,
        );
        _bases[id] = common;
        return next;
      });
      if (!there) return;
      await _save();

      if (plan.pushes && problem == null && round < 3 && !stopped()) {
        final sends = free ? plan.upload : const <MemeImage>[];
        if (sends.isNotEmpty || plan.edited.isNotEmpty || plan.givesName) {
          final writer = await _openWriter();
          if (writer == null) {
            unsent = plan.upload.length + plan.edited.length;
          } else {
            try {
              await _push(id, plan, sends, writer, server);
              await access.loadCatalog(refresh: true);
              if (access.problem.value case final failure?) {
                throw MemeServerException(failure);
              }
              library = memes.library.value ?? library;
              continue;
            } on MemeServerException catch (error) {
              // What the server has still comes here.
              problem = error.message;
            } finally {
              writer.close();
            }
          }
        }
      }

      final waiting =
          plan.download.where((image) => !_has(library, image.id)).length +
          (unsent == 0 ? plan.upload.length : 0);
      if (waiting > 0 && !free) {
        _say(
          id,
          MemeSyncStatus(
            phase: MemeSyncPhase.waiting,
            waiting: waiting,
            unsent: unsent,
          ),
        );
        return;
      }
      if (plan.download.isNotEmpty) await _download(id, server, plan, stopped);
      if (stopped()) return;
      _allowed.remove(id);
      _say(
        id,
        MemeSyncStatus(
          phase: problem == null ? MemeSyncPhase.current : MemeSyncPhase.failed,
          unsent: unsent,
          problem: problem,
        ),
      );
      return;
    }
  }

  static bool _has(MemeLibrary library, String id) =>
      library.images[id]?.asset.hasData ?? false;

  Future<void> _push(
    String id,
    MemeSyncPlan plan,
    List<MemeImage> sends,
    MemeLibraryWriter writer,
    MemeServerSet server,
  ) async {
    final set = MemeLibraryAccess.instance.library.value?.sets[id];
    if (set == null) return;
    if (plan.givesName) await writer.renameSet(id, set.name);
    if (plan.edited.isNotEmpty) {
      await writer.editTemplates(plan.edited);
      // Sent: whatever the server makes of them is right from now on.
      final base = _bases[id];
      if (base != null) {
        _bases[id] = base.copyWith(
          templates: {
            ...base.templates,
            for (final image in plan.edited) image.id: memeLayoutPrint(image),
          },
        );
      }
    }
    if (sends.isNotEmpty) {
      // Only the new ones: the writer keeps everything else of the set.
      final complete = await writer.upload(
        set,
        sends,
        onProgress: (done, total) => _say(
          id,
          MemeSyncStatus(
            phase: MemeSyncPhase.working,
            done: done,
            total: total,
          ),
        ),
        cancelled: () => _paused || _closed || !isOn(id),
      );
      if (!complete) return;
      final base = _bases[id];
      if (base != null) {
        _bases[id] = base.copyWith(
          templates: {
            ...base.templates,
            for (final image in sends) image.id: memeLayoutPrint(image),
          },
        );
      }
    }
    await _save();
  }

  /// Loads the templates [MemeSyncPlan.download] and takes them over in
  /// parts, so an interruption costs little.
  Future<void> _download(
    String id,
    MemeServerSet server,
    MemeSyncPlan plan,
    bool Function() stopped,
  ) async {
    final memes = MemeLibraryAccess.instance;
    final staging = await memes.createStaging();
    final total = plan.download.length;
    var done = 0;
    try {
      for (var from = 0; from < total && !stopped(); from += _batch) {
        final part = plan.download.skip(from).take(_batch).toList();
        final loaded = <String, MemeImage>{};
        Object? failure;
        var next = 0;
        Future<void> lane() async {
          while (next < part.length && failure == null && !stopped()) {
            final template = part[next++];
            try {
              loaded[template.id] = await _picture(template, staging);
            } on Object catch (error) {
              failure ??= error;
              return;
            }
            _say(
              id,
              MemeSyncStatus(
                phase: MemeSyncPhase.working,
                done: ++done,
                total: total,
              ),
            );
          }
        }

        await Future.wait([for (var i = 0; i < _lanes; i++) lane()]);
        if (loaded.isNotEmpty) {
          await memes.update((library) {
            final set = library.sets[id];
            final base = _bases[id];
            if (set == null || base == null) return library;
            final known = set.imageIds.toSet();
            final next = library
                .withImages(loaded.values)
                .withSet(
                  set.copyWith(
                    versionId: newMemeUuid(),
                    imageIds: [
                      ...set.imageIds,
                      for (final image in part)
                        if (loaded.containsKey(image.id) &&
                            !known.contains(image.id))
                          image.id,
                    ],
                  ),
                );
            _bases[id] = base.copyWith(
              templates: {
                ...base.templates,
                for (final image in part)
                  if (loaded.containsKey(image.id))
                    image.id: memeLayoutPrint(image),
              },
            );
            return MemeSyncPlan.withServerVersion(next, id, server);
          });
          await _save();
        }
        if (failure case final error?) throw error;
      }
    } finally {
      await staging?.dispose();
    }
  }

  /// [template] of the server with its bytes, from this device when another
  /// set has the picture.
  Future<MemeImage> _picture(MemeImage template, MediaStaging? staging) async {
    final own = MemeLibraryAccess.instance.library.value?.images[template.id];
    if (own != null && own.asset.hasData) {
      return own
          .copyWith(name: template.name)
          .withLayout(template.boxes, template.crop);
    }
    final image = await MemeServerAccess.instance.loadPicture(
      template.id,
      template: template,
    );
    Future<MediaAsset> kept(MediaAsset asset) async {
      final bytes = asset.bytes!;
      if (await computeInBackground(_hashOf, bytes) != asset.id) {
        throw const MemeServerException('Unerwartete Antwort des Servers.');
      }
      return staging?.keep(asset) ?? asset;
    }

    return MemeImage(
      asset: await kept(image.asset),
      name: image.name,
      boxes: image.boxes,
      crop: image.crop,
      poster: switch (image.poster) {
        final poster? => await kept(poster),
        null => null,
      },
    );
  }

  static String _hashOf(Uint8List bytes) => sha256.convert(bytes).toString();
}
