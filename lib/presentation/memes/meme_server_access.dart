/// The fixed meme sets of the host's own server (#116, #228): the catalog for
/// the set pickers, the templates of the sets a host plays, and single
/// pictures for the views.
///
/// Only a device that knows the server and has the key of its sets can read
/// them (`server_library/`). Everywhere else the feature is simply absent: no
/// server sets are offered.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../core/models/models.dart';
import '../../core/net/block_grants.dart';
import '../../core/net/meme_lan_store.dart';
import '../../core/net/room_keys.dart';
import '../../core/net/meme_server_store.dart';
import 'server_library/server_library.dart';

/// Access to the server's meme store for the whole app.
class MemeServerAccess {
  /// Creates access on [store]; `null` means "no server sets here".
  MemeServerAccess(MemeServerStore? store) : _store = store, _open = null;

  /// Access with the server and the key this device has at the moment.
  MemeServerAccess._ofDevice() : _open = openServerLibrary;

  /// The access of this app.
  static MemeServerAccess instance = MemeServerAccess._ofDevice();

  /// Whether this is the web app. Only tests change it.
  static bool inBrowser = kIsWeb;

  /// The LAN host's pictures of the party this device plays while the host
  /// streams them (experimental, #211); `null` otherwise.
  static MemeServerAccess? lanParty;

  /// Replaces [instance] (tests).
  @visibleForTesting
  static void use(MemeServerAccess access) => instance = access;

  final Future<MemeServerStore?> Function()? _open;
  MemeServerStore? _store;

  /// The store, or `null` where there is none or nobody asked for it yet
  /// ([ready]).
  MemeServerStore? get store => _store;

  /// The store with the server and the key as they are set up now.
  Future<MemeServerStore?> ready() async {
    if (_open case final open?) _store = await open();
    return _store;
  }

  /// Why the sets of the server cannot be offered (a German key), although
  /// this device has their key; `null` when all is well.
  final ValueNotifier<String?> problem = ValueNotifier(null);

  /// The sets the server offers; empty until loaded, without a store and
  /// when the server cannot be reached.
  final ValueNotifier<List<MemeServerSetInfo>> catalog = ValueNotifier(
    const [],
  );

  /// The server sets loaded for hosting or a preview, by set id.
  final Map<String, MemeServerSet> loadedSets = {};

  /// What [loadedSets] were loaded from ([MemeServerSetInfo.hash]).
  final _loadedHashes = <String, String>{};

  final _playable = <String>{};

  /// Notes that this device gets the templates [ids] from the server: those
  /// of a recovered party, whose sets were loaded before.
  void remember(Iterable<String> ids) => _playable.addAll(ids);

  /// Whether this device gets a template of [meme] from the server.
  bool plays(MemeState? meme) =>
      meme != null && meme.templates.keys.any(_playable.contains);

  /// Whether this device plays the set [ref] from the server.
  bool holds(MemeSetRef ref) => loadedSets[ref.id]?.versionId == ref.versionId;

  Future<List<MemeServerSetInfo>>? _catalogLoad;
  final _sinceCatalog = Stopwatch();

  /// How long the catalog counts as up to date.
  static const _fresh = Duration(seconds: 30);

  /// The catalog entry of the set [id], if the server has it.
  MemeServerSetInfo? info(String id) =>
      catalog.value.where((set) => set.id == id).firstOrNull;

  /// Loads the catalog, again when it is older than [_fresh] ([refresh]: in
  /// any case): other devices and bots change the sets. Never fails: without
  /// a server there are no sets, and [problem] says why a known one has none.
  Future<List<MemeServerSetInfo>> loadCatalog({bool refresh = false}) {
    if (refresh || _sinceCatalog.isRunning && _sinceCatalog.elapsed > _fresh) {
      _catalogLoad = null;
      _sinceCatalog
        ..stop()
        ..reset();
    }
    return _catalogLoad ??= () async {
      try {
        final store = await ready();
        if (store == null) {
          // Set up later without a restart of the app.
          _catalogLoad = null;
          problem.value = null;
          return catalog.value = const [];
        }
        final sets = await store.catalog();
        problem.value = null;
        _sinceCatalog
          ..reset()
          ..start();
        catalog.value = sets;
        return sets;
      } on Object catch (error) {
        // Asked again the next time somebody needs it.
        _catalogLoad = null;
        problem.value = error is MemeServerException
            ? error.message
            : 'Der Server ist nicht erreichbar.';
        return catalog.value;
      }
    }();
  }

  /// The sets of [refs] that are played from the server on a device with
  /// [library], as the catalog names them (see [memeSetPlaysFromServer]).
  List<MemeServerSetInfo> serverSetsOf(
    Iterable<MemeSetRef> refs,
    MemeLibrary library,
  ) => [
    for (final ref in refs)
      if (info(ref.id) case final set?
          when memeSetPlaysFromServer(ref, library, set.versionId) &&
              // Without the server the same set of this device plays.
              (problem.value == null || !library.has(ref)))
        set,
  ];

  /// Loads the templates (without pictures) of the server sets among
  /// [refs] into [loadedSets]. Throws [MemeServerSetFailure] naming the
  /// first set the server did not deliver.
  Future<void> loadSets(Iterable<MemeSetRef> refs, MemeLibrary library) async {
    final store = await ready();
    if (store == null) return;
    for (final set in serverSetsOf(refs, library)) {
      if (loadedSets[set.id]?.versionId == set.versionId &&
          _loadedHashes[set.id] == set.hash) {
        continue;
      }
      try {
        final loaded = loadedSets[set.id] = await store.loadSet(set.id);
        _loadedHashes[set.id] = set.hash;
        remember([for (final image in loaded.images) image.id]);
      } on Object catch (error) {
        throw MemeServerSetFailure(set.name, error);
      }
    }
  }

  /// Best effort before a preview: catalog and sets of [quiz], so the
  /// preview plays server sets like a hosted game. Without a reachable
  /// server nothing changes.
  Future<void> prepare(Quiz quiz, MemeLibrary library) async {
    if (quiz.format case final MemeFormat format) {
      await loadCatalog();
      try {
        await loadSets(format.sets, library);
      } on MemeServerSetFailure {
        // The preview then shows the set as missing, as before.
      }
    }
  }

  /// Built assets by their bytes: as long as the store keeps the bytes of a
  /// picture, every view gets the same asset (no second Base64 copy, the
  /// same bytes for the image cache).
  static final _assets = Expando<MediaAsset>('MemeServerAccess.assets');

  MediaAsset _asset(String id, String? mimeType, Uint8List bytes) =>
      _assets[bytes] ??= MediaAsset.fetched(
        id: id,
        mimeType:
            mimeType ??
            MediaAsset.sniffPictureType(bytes) ??
            (throw const MemeServerException('Unbekanntes Bildformat.')),
        bytes: bytes,
      );

  MemeImage _image(
    String id,
    MemeImage? template,
    Uint8List bytes,
    Uint8List? poster,
  ) {
    final asset = _asset(id, template?.asset.mimeType, bytes);
    final still = template?.poster;
    return MemeImage(
      asset: asset,
      name: template?.name ?? '',
      boxes: template?.boxes ?? const [],
      crop: template?.crop,
      poster: still != null && poster != null && asset.mimeType == 'video/mp4'
          ? _asset(still.id, still.mimeType, poster)
          : null,
    );
  }

  /// The template [id] with its bytes when they are in memory already
  /// (shown without a loading state). [template] is what the game knows
  /// about it (type, poster, boxes); without it the type is read from the
  /// bytes.
  MemeImage? cachedPicture(String id, {MemeImage? template}) {
    final store = this.store;
    final bytes = store?.cachedAsset(id);
    if (store == null || bytes == null) return null;
    try {
      return _image(id, template, bytes, switch (template?.poster) {
        final poster? => store.cachedAsset(poster.id),
        null => null,
      });
    } on Object {
      return null;
    }
  }

  /// Loads the template [id] with its bytes from the server (and the
  /// poster of a video; a poster that fails is left out). Throws when there
  /// is no store or the picture cannot be loaded.
  Future<MemeImage> loadPicture(String id, {MemeImage? template}) async {
    final store = this.store ?? await ready();
    if (store == null) {
      throw const MemeServerException('Kein Server mit Meme-Sets.');
    }
    final poster = switch (template?.poster) {
      final poster? =>
        store
            .asset(poster.id)
            .then<Uint8List?>((bytes) => bytes, onError: (Object _) => null),
      null => Future<Uint8List?>.value(),
    };
    final bytes = await store.asset(id);
    try {
      return _image(id, template, bytes, await poster);
    } on JsonContractException catch (error) {
      throw MemeServerException(error.message);
    }
  }
}

/// A server set could not be loaded for hosting.
final class MemeServerSetFailure implements Exception {
  /// Creates the failure for the set called [setName].
  const MemeServerSetFailure(this.setName, this.cause);

  final String setName;
  final Object cause;

  @override
  String toString() => 'MemeServerSetFailure($setName): $cause';
}

/// Gives the TV below the LAN host's meme pictures (#192), so a smart TV or a
/// stick without a meme library shows a Meme-Party. Nothing is loaded before
/// the stage shows it, and a picture of the device's own library comes first.
class TvMemePictures extends StatefulWidget {
  /// Loads from [host] with [credential]; without one (a host on the
  /// internet, an older one) the TV shows its own library only.
  const TvMemePictures({
    required this.host,
    required this.credential,
    required this.child,
    this.grants,
    this.streamed = false,
    super.key,
  });

  final Uri? host;

  /// Opens the pictures of an encrypted room (#228) while its host sends
  /// them ([streamed]).
  final BlockGrants? grants;
  final bool streamed;

  /// Asked for every request: a reconnected TV gets a new one.
  final String? Function() credential;
  final Widget child;

  /// The stage on a player's own screen (`PlayerStage`): it shows the
  /// pictures from [access], the source of that player.
  static Widget shared({
    required MemeServerAccess? access,
    required Widget child,
  }) => _TvMemeScope(access: access, child: child);

  static MemeServerAccess? _accessOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_TvMemeScope>()?.access;

  @override
  State<TvMemePictures> createState() => _TvMemePicturesState();
}

class _TvMemePicturesState extends State<TvMemePictures> {
  LanMemeStore? _store;
  MemeServerAccess? _access;

  void _sync() {
    final host = widget.host;
    final sealed =
        host != null && widget.grants != null && RoomKeys.of(host) != null;
    if (sealed && !widget.streamed) {
      _close();
      return;
    }
    if (host == null || !sealed && widget.credential() == null) {
      // A TV that is reconnecting keeps what it has.
      if (widget.host != null) return;
      _close();
      return;
    }
    if (_store != null) return;
    final store = LanMemeStore(
      host,
      credential: () => widget.credential(),
      credentialHeader: 'x-quizmo-tv',
      grants: sealed ? widget.grants : null,
    );
    _store = store;
    _access = MemeServerAccess(store);
  }

  void _close() {
    final store = _store;
    _store = null;
    _access = null;
    if (store != null) unawaited(store.close());
  }

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(TvMemePictures oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A new read credential changes the query, not the host.
    if (oldWidget.host?.authority != widget.host?.authority) _close();
    _sync();
  }

  @override
  void dispose() {
    _close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _TvMemeScope(access: _access, child: widget.child);
}

class _TvMemeScope extends InheritedWidget {
  const _TvMemeScope({required this.access, required super.child});

  final MemeServerAccess? access;

  @override
  bool updateShouldNotify(_TvMemeScope old) => !identical(old.access, access);
}

/// Tells the meme views below whether pictures this device does not hold are
/// loaded by id: from the host while it sends them, or from the server whose
/// fixed sets this device plays. Any other party keeps showing "missing on
/// this device".
class MemeServerPictures extends InheritedWidget {
  /// Enables loading by id for [child] when [enabled].
  const MemeServerPictures({
    required this.enabled,
    required super.child,
    this.access,
    super.key,
  });

  /// The scope for the party [meme]; [lan] is the LAN host's picture source
  /// of a player without the sets while the host streams (#211).
  MemeServerPictures.forParty(
    MemeState? meme, {
    required super.child,
    MemeServerAccess? lan,
    super.key,
  }) : enabled =
           (meme?.usesServerSets ?? false) ||
           MemeServerAccess.instance.plays(meme) ||
           ((meme?.streamed ?? false) && lan != null),
       access = (meme?.streamed ?? false) ? lan : null;

  /// The scope of the TV stage for [meme]: pictures come from the host when it
  /// serves them ([TvMemePictures], #192); the host's own TV preview loads
  /// those of a fixed set from the server.
  static Widget forTv(
    BuildContext context,
    MemeState? meme, {
    required Widget child,
  }) {
    final lan = TvMemePictures._accessOf(context);
    final fromServer = lan == null && MemeServerAccess.instance.plays(meme);
    return MemeServerPictures(
      enabled: fromServer || lan != null,
      access: fromServer ? null : lan,
      child: child,
    );
  }

  final bool enabled;

  /// Where pictures come from; `null`: the server of this device's host app.
  final MemeServerAccess? access;

  /// The picture source for the views below.
  static MemeServerAccess accessOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<MemeServerPictures>()?.access ??
      MemeServerAccess.instance;

  /// Whether pictures may be loaded from the server here.
  static bool enabledIn(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<MemeServerPictures>()
          ?.enabled ??
      false;

  @override
  bool updateShouldNotify(MemeServerPictures oldWidget) =>
      oldWidget.enabled != enabled || !identical(oldWidget.access, access);
}
