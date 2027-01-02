/// Changing the fixed meme sets of a server (#260): an installed app with
/// their key and a write token uploads its own sets and edits the ones there.
///
/// The server only stores blocks it cannot read. Every change therefore goes
/// the same way: new pictures first, then the changed sets as new blocks, and
/// at last the list of the sets, which the server replaces only when nobody
/// else did so meanwhile. Otherwise the change is made again on the newer
/// list, so the app and a bot can work at the same time. An interrupted change
/// leaves the list as it was.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../crypto/library_key.dart';
import '../crypto/streaming_aead.dart' show DamagedDataException;
import '../data/background.dart';
import '../data/meme_store_writer.dart';
import '../models/models.dart';
import 'meme_server_store.dart';
import 'relay_access.dart';

/// How full the server's store is.
typedef MemeLibrarySpace = ({int used, int limit});

/// The sets to write again by their id, and the ids of those to remove.
typedef _Change = ({Map<String, JsonMap> sets, Set<String> removed});

/// Writes to the store of one server.
final class MemeLibraryWriter {
  /// Creates the writer. [newest] is the highest catalog number this device
  /// has seen; [onNewer] gets a higher one.
  MemeLibraryWriter({
    required this.access,
    required this.key,
    required String token,
    this.newest = 0,
    this.onNewer,
    http.Client? client,
  }) : _token = token,
       _client = client ?? http.Client();

  /// The server and its sign-in.
  final RelayAccess access;

  /// Seals and opens the blocks.
  final LibraryKey key;

  /// See the constructor.
  int newest;

  /// See the constructor.
  final void Function(int number)? onNewer;

  final String _token;
  final http.Client _client;

  /// How often a change starts again after somebody else changed the sets.
  static const _attempts = 6;

  /// Uploads at the same time.
  static const _lanes = 3;

  /// Contents of sets by their hash: they never change.
  final _sets = <String, JsonMap>{};

  Future<http.Response> _send(
    String method,
    String id, {
    Uint8List? body,
    Map<String, String> headers = const {},
  }) async {
    final request =
        http.Request(method, access.origin.replace(path: '/library/$id'))
          // A sign-in page is no answer, and the token goes nowhere else.
          ..followRedirects = false
          ..headers.addAll({
            for (final entry in access.headers.entries)
              // The token takes the place of a password in front of the server.
              if (entry.key.toLowerCase() != 'authorization')
                entry.key: entry.value,
            'authorization': 'Bearer $_token',
            ...headers,
          });
    if (body != null) {
      request
        ..headers['content-type'] = 'application/octet-stream'
        ..bodyBytes = body;
    }
    try {
      // Large files on a slow line take their time.
      return await () async {
        return http.Response.fromStream(await _client.send(request));
      }().timeout(Duration(seconds: 60 + (body?.length ?? 0) ~/ 30000));
    } on Exception {
      throw const MemeServerException('Der Server ist nicht erreichbar.');
    }
  }

  static Never _refused(http.Response response) =>
      throw MemeServerException(switch (response.statusCode) {
        >= 300 && < 400 || 403 => 'Der Server verlangt eine Anmeldung.',
        401 => 'Der Server nimmt dieses Schreib-Token nicht an.',
        404 => 'Auf diesem Server lassen sich Meme-Sets nicht ändern.',
        413 => 'Ein Bild oder Video ist dem Server zu groß.',
        429 => 'Zu viele Versuche. Warte eine Minute.',
        507 => 'Auf dem Server ist kein Platz mehr für Meme-Sets.',
        _ => 'Unerwartete Antwort des Servers.',
      }, statusCode: response.statusCode);

  static const _damaged = MemeServerException(
    'Unerwartete Antwort des Servers.',
  );

  Future<JsonMap> _overview() async {
    final response = await _send('GET', '');
    if (response.statusCode != 200) _refused(response);
    try {
      return jsonDecode(utf8.decode(response.bodyBytes)) as JsonMap;
    } on Object {
      throw _damaged;
    }
  }

  /// How full the store is. Also tells whether the server takes the token.
  Future<MemeLibrarySpace> space() async {
    final overview = await _overview();
    return switch (overview) {
      {'used': final int used, 'limit': final int limit} => (
        used: used,
        limit: limit,
      ),
      _ => throw _damaged,
    };
  }

  /// Writes a new block; does nothing when it is there already.
  Future<void> _create(String id, Uint8List bytes) async {
    final sealed = await _seal(key, id, bytes);
    final response = await _send(
      'PUT',
      id,
      body: sealed,
      headers: const {'if-none-match': '*'},
    );
    if (response.statusCode != 201 && response.statusCode != 412) {
      _refused(response);
    }
  }

  /// The list of the sets and its version; an empty one without a version on
  /// a server that has none yet.
  Future<({MemeStoreCatalog content, String? version})> _catalog() async {
    final id = await key.catalogBlock();
    final response = await _send('GET', id);
    if (response.statusCode == 404) {
      return (content: const MemeStoreCatalog(), version: null);
    }
    if (response.statusCode != 200) _refused(response);
    final version = response.headers['etag'];
    if (version == null) throw _damaged;
    final MemeStoreCatalog content;
    try {
      content = MemeStoreCatalog.decode(
        utf8.decode(await _open(key, id, response.bodyBytes)),
      );
    } on MemeStoreException {
      throw const MemeServerException(
        'Die Sets auf dem Server brauchen ein neueres Quizmo.',
      );
    } on Exception {
      throw const MemeServerException(
        'Die Liste der Sets auf dem Server ist beschädigt.',
      );
    }
    if (content.number < newest) {
      throw const MemeServerException(
        'Der Server liefert eine ältere Liste der Sets als früher.',
      );
    }
    _saw(content.number);
    final hashes = {for (final set in content.sets) set.hash};
    _sets.removeWhere((hash, _) => !hashes.contains(hash));
    return (content: content, version: version);
  }

  void _saw(int number) {
    if (number <= newest) return;
    newest = number;
    onNewer?.call(number);
  }

  /// The content of a set as it is stored: fields of a newer app stay.
  Future<JsonMap> _raw(MemeStoreCatalogEntry entry) async {
    if (_sets[entry.hash] case final known?) return known;
    final id = await key.setBlock(entry.hash);
    final response = await _send('GET', id);
    if (response.statusCode != 200) _refused(response);
    try {
      final bytes = await _open(key, id, response.bodyBytes);
      if (sha256.convert(bytes).toString() != entry.hash) throw _damaged;
      final json = jsonDecode(utf8.decode(bytes)) as JsonMap;
      _imagesOf(json);
      return _sets[entry.hash] = json;
    } on Object {
      throw _damaged;
    }
  }

  static List<JsonMap> _imagesOf(JsonMap set) => [
    for (final image in set['images']! as List<Object?>) image! as JsonMap,
  ];

  static String? _idOf(Object? asset) =>
      asset is JsonMap ? asset['id'] as String? : null;

  static String? _templateId(JsonMap image) => _idOf(image['asset']);

  /// The sets of the server.
  Future<List<MemeStoreCatalogEntry>> sets() async =>
      (await _catalog()).content.sets;

  /// The templates of the set [setId] as they are now, `null` without it.
  Future<MemeServerSet?> load(String setId) async {
    final entry = (await sets()).where((set) => set.id == setId).firstOrNull;
    return entry == null ? null : MemeServerSet.fromJson(await _raw(entry));
  }

  /// Makes the change [plan] finds for the list it is given, again and again
  /// until nobody else was faster.
  Future<void> _change(
    Future<_Change> Function(MemeStoreCatalog catalog) plan,
  ) async {
    for (var attempt = 0; attempt < _attempts; attempt++) {
      final (content: before, :version) = await _catalog();
      final (:sets, :removed) = await plan(before);
      if (sets.isEmpty && removed.isEmpty) return;
      final entries = <MemeStoreCatalogEntry>[];
      for (final set in sets.values) {
        final bytes = utf8.encode(jsonEncode(set));
        final hash = sha256.convert(bytes).toString();
        await _create(await key.setBlock(hash), bytes);
        _sets[hash] = set;
        entries.add(
          MemeStoreCatalogEntry(
            id: set['id']! as String,
            versionId: set['versionId']! as String,
            name: set['name']! as String,
            count: (set['images']! as List<Object?>).length,
            hash: hash,
          ),
        );
      }
      // Seconds, like the import tool; never lower than anything seen.
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final least = before.number > newest ? before.number : newest;
      final next = MemeStoreCatalog(
        sets: [
          for (final set in before.sets)
            if (!removed.contains(set.id)) set,
        ],
      ).merged(entries, number: now > least ? now : least + 1);
      final id = await key.catalogBlock();
      final response = await _send(
        'PUT',
        id,
        body: await _seal(key, id, utf8.encode(next.encode())),
        headers: version == null
            ? const {'if-none-match': '*'}
            : {'if-match': version},
      );
      switch (response.statusCode) {
        case 201 || 204:
          _saw(next.number);
          return;
        case 412:
          // Somebody else changed the sets: once more with theirs.
          continue;
        default:
          _refused(response);
      }
    }
    throw const MemeServerException(
      'Die Sets werden gerade woanders geändert. Versuch es gleich noch einmal.',
    );
  }

  /// Uploads [set] with its templates [images]. Pictures the server has
  /// already are not sent again, so an interrupted upload simply goes on.
  ///
  /// A set the server knows loses nothing: templates that were added there
  /// stay, and so do their text boxes; only missing boxes are filled in.
  /// Returns `false` when [cancelled] stopped it before the set was listed.
  Future<bool> upload(
    MemeSet set,
    List<MemeImage> images, {
    void Function(int done, int total)? onProgress,
    bool Function()? cancelled,
  }) async {
    final stored = switch ((await _overview())['blocks']) {
      final List<Object?> blocks => {for (final block in blocks) _idOf(block)},
      _ => throw _damaged,
    };
    final assets = <String, MediaAsset>{
      for (final image in images) ...{
        image.asset.id: image.asset,
        ?image.poster?.id: ?image.poster,
      },
    }.values.toList();
    var next = 0;
    var done = 0;
    var failed = false;
    onProgress?.call(0, assets.length);
    Future<void> lane() async {
      while (next < assets.length && !failed && !(cancelled?.call() ?? false)) {
        final asset = assets[next++];
        try {
          final block = (await key.grantFor(asset.id, asset.mimeType)).blockId;
          // Asking also keeps a clean-up elsewhere from taking it away.
          if (!stored.contains(block) ||
              (await _send('HEAD', block)).statusCode != 200) {
            await _create(block, _bytesOf(asset));
          }
        } on Object {
          failed = true;
          rethrow;
        }
        done++;
        onProgress?.call(done, assets.length);
      }
    }

    await Future.wait([for (var i = 0; i < _lanes; i++) lane()]);
    if (done < assets.length || (cancelled?.call() ?? false)) return false;

    await _change((catalog) async {
      final own = MemeStoreSet(
        id: set.id,
        versionId: set.versionId,
        name: set.name,
        images: images,
      ).toJson();
      final entry = catalog.sets.where((known) => known.id == set.id);
      if (entry.isEmpty) return (sets: {set.id: own}, removed: <String>{});
      final there = await _raw(entry.first);
      final mine = {
        for (final image in _imagesOf(own)) _templateId(image): image,
      };
      final merged = [
        for (final image in _imagesOf(there))
          switch (mine.remove(_templateId(image))) {
            final local? when _boxes(image).isEmpty => _withLayout(
              image,
              local,
            ),
            _ => image,
          },
        ...mine.values,
      ];
      final same = {for (final image in merged) _templateId(image)};
      final result = <String, Object?>{
        ...there,
        // Exactly the templates of this device: then also the same version,
        // and quizzes with this set find it on the server.
        'versionId': same.length == images.length
            ? set.versionId
            : same.length == _imagesOf(there).length
            ? there['versionId']
            : newMemeUuid(),
        'images': merged,
      };
      return (
        sets: {if (jsonEncode(result) != jsonEncode(there)) set.id: result},
        removed: <String>{},
      );
    });
    return true;
  }

  static Uint8List _bytesOf(MediaAsset asset) {
    try {
      final bytes = asset.bytes;
      if (bytes != null && sha256.convert(bytes).toString() == asset.id) {
        return bytes;
      }
    } on Object {
      // Said below.
    }
    throw const MemeServerException(
      'Ein Bild des Sets lässt sich auf diesem Gerät nicht lesen.',
    );
  }

  static List<Object?> _boxes(JsonMap image) =>
      image['boxes'] as List<Object?>? ?? const [];

  /// [image] with the text boxes and the crop of [other], and nothing else.
  static JsonMap _withLayout(JsonMap image, JsonMap other) =>
      {...image, 'boxes': other['boxes'], 'crop': other['crop']}
        ..removeWhere((name, value) => name == 'crop' && value == null);

  /// Stores the name, the text boxes and the crop of [edited] in every set
  /// that has this picture. They belong to the picture: no new set version.
  Future<void> editTemplate(MemeImage edited) => editTemplates([edited]);

  /// [editTemplate] for several at once. Fails when the server has none of
  /// them any more.
  Future<void> editTemplates(List<MemeImage> edited) => _change((
    catalog,
  ) async {
    final own = {
      for (final image in edited)
        image.id: (name: image.name, json: image.toJson(includeData: false)),
    };
    final changed = <String, JsonMap>{};
    var found = false;
    for (final entry in catalog.sets) {
      final set = await _raw(entry);
      final images = _imagesOf(set);
      if (!images.any((image) => own.containsKey(_templateId(image)))) continue;
      found = true;
      final next = <String, Object?>{
        ...set,
        'images': [
          for (final image in images)
            if (own[_templateId(image)] case final mine?)
              {..._withLayout(image, mine.json), 'name': mine.name}
            else
              image,
        ],
      };
      if (jsonEncode(next) != jsonEncode(set)) changed[entry.id] = next;
    }
    if (!found) {
      throw const MemeServerException(
        'Diese Vorlage gibt es auf dem Server nicht mehr.',
      );
    }
    return (sets: changed, removed: <String>{});
  });

  /// Takes the templates [ids] out of the set [setId].
  Future<void> removeTemplates(String setId, Set<String> ids) =>
      _editSet(setId, (set) {
        final images = _imagesOf(set);
        final kept = [
          for (final image in images)
            if (!ids.contains(_templateId(image))) image,
        ];
        return kept.length == images.length
            ? null
            : {...set, 'versionId': newMemeUuid(), 'images': kept};
      });

  /// Calls the set [setId] [name] from now on.
  Future<void> renameSet(String setId, String name) => _editSet(
    setId,
    (set) => set['name'] == name ? null : {...set, 'name': name},
  );

  Future<void> _editSet(String setId, JsonMap? Function(JsonMap set) edit) =>
      _change((catalog) async {
        final entry = catalog.sets.where((set) => set.id == setId).firstOrNull;
        if (entry == null) {
          throw const MemeServerException('Der Server hat dieses Set nicht.');
        }
        return (sets: {setId: ?edit(await _raw(entry))}, removed: <String>{});
      });

  /// Takes the set [setId] off the list. Its pictures stay until [cleanUp].
  Future<void> removeSet(String setId) => _change(
    (catalog) async => (
      sets: <String, JsonMap>{},
      removed: {
        for (final set in catalog.sets)
          if (set.id == setId) setId,
      },
    ),
  );

  /// Removes the blocks no set needs any more. The server keeps everything
  /// that was used within the last day; that is counted as `later`. Blocks
  /// this key does not open belong to somebody else and stay.
  Future<({int removed, int later})> cleanUp() async {
    final overview = await _overview();
    final (content: catalog, :version) = await _catalog();
    // Without a list nothing says what is needed.
    if (version == null) return (removed: 0, later: 0);
    final needed = <String>{await key.catalogBlock()};
    for (final entry in catalog.sets) {
      needed.add(await key.setBlock(entry.hash));
      for (final image in _imagesOf(await _raw(entry))) {
        for (final id in [_templateId(image), _idOf(image['poster'])]) {
          if (id != null) needed.add((await key.grantFor(id, '')).blockId);
        }
      }
    }
    var removed = 0;
    var later = 0;
    final blocks = overview['blocks'];
    if (blocks is! List<Object?>) throw _damaged;
    for (final id in blocks.map(_idOf).nonNulls) {
      if (needed.contains(id) || !await _isOurs(id)) continue;
      switch ((await _send('DELETE', id)).statusCode) {
        case 204:
          removed++;
        case 409:
          later++;
        case 404:
          break;
        default:
          throw _damaged;
      }
    }
    return (removed: removed, later: later);
  }

  /// Whether the block [id] was made with this key. Read where games read it,
  /// because asking the store would count as a use.
  Future<bool> _isOurs(String id) async {
    try {
      final request =
          http.Request('GET', access.origin.replace(path: '/blocks/$id'))
            ..followRedirects = false
            ..headers.addAll(access.headers);
      final response = await http.Response.fromStream(
        await _client.send(request),
      ).timeout(const Duration(minutes: 5));
      if (response.statusCode != 200) return false;
      await _open(key, id, response.bodyBytes);
      return true;
    } on DamagedDataException {
      return false;
    } on Exception {
      throw const MemeServerException('Der Server ist nicht erreichbar.');
    }
  }

  /// Closes the connection.
  void close() => _client.close();
}

Future<Uint8List> _seal(LibraryKey key, String id, Uint8List bytes) =>
    runInBackground(() => key.seal(id, bytes));

Future<Uint8List> _open(LibraryKey key, String id, Uint8List block) =>
    runInBackground(() => key.open(id, block));
