/// Meme sets that live on the server (#116, server-hosted sets): the catalog
/// of the sets, the templates of one set without bytes, and single pictures
/// by id.
///
/// The server that delivers the web client offers them below its own origin:
///
/// * `GET /memes/catalog` → `{"version":1,"sets":[{id,versionId,name,count}]}`
/// * `GET /memes/sets/<setId>` → `{id,versionId,name,images:[…]}` with every
///   image as `MemeImage.toJson(includeData: false)`
/// * `GET /memes/i/<assetId>` → the bytes of one picture, video or poster
///
/// Nothing here authenticates: the requests go to the page's own origin, so
/// the browser adds whatever the reverse proxy asks for (Basic Auth, the
/// access cookie). A set is never loaded in bulk; devices fetch the one
/// picture they show.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:equatable/equatable.dart';
import 'package:http/http.dart' as http;

import '../models/json.dart';
import '../models/meme.dart';
import '../models/meme_game.dart';
import '../models/quiz_format.dart';

/// A set in the server's catalog.
final class MemeServerSetInfo extends Equatable {
  /// Creates the entry.
  const MemeServerSetInfo({
    required this.id,
    required this.versionId,
    required this.name,
    required this.count,
  });

  /// Restores an entry from [json].
  factory MemeServerSetInfo.fromJson(JsonMap json) => MemeServerSetInfo(
    id: json.readString('id'),
    versionId: json.readString('versionId'),
    name: json.readString('name'),
    count: json.readInt('count'),
  );

  final String id;
  final String versionId;
  final String name;

  /// Number of templates in the set.
  final int count;

  /// The reference a quiz stores for this set.
  MemeSetRef get ref => MemeSetRef(id: id, versionId: versionId, name: name);

  @override
  List<Object?> get props => [id, versionId, name, count];
}

/// The templates of one server set, without picture bytes.
final class MemeServerSet {
  /// Creates the set.
  const MemeServerSet({
    required this.id,
    required this.versionId,
    required this.name,
    required this.images,
  });

  /// Restores a set from [json]. A template the app cannot read (a newer
  /// format, a broken entry) is left out instead of failing the whole set.
  factory MemeServerSet.fromJson(JsonMap json) {
    final images = json['images'];
    if (images is! List<Object?>) {
      throw const JsonContractException('"images" muss eine Liste sein.');
    }
    final templates = <MemeImage>[];
    final seen = <String>{};
    for (final entry in images) {
      try {
        final image = MemeImage.fromJson(entry as JsonMap).withoutData();
        if (seen.add(image.id)) templates.add(image);
      } on Object {
        continue;
      }
    }
    return MemeServerSet(
      id: json.readString('id'),
      versionId: json.readString('versionId'),
      name: json.readString('name'),
      images: templates,
    );
  }

  final String id;
  final String versionId;
  final String name;

  /// The templates in the order of the set, metadata only.
  final List<MemeImage> images;

  /// The reference a quiz stores for this set.
  MemeSetRef get ref => MemeSetRef(id: id, versionId: versionId, name: name);
}

/// The server's meme store could not answer (unreachable, not found, an
/// answer the app does not understand).
final class MemeServerException implements Exception {
  /// Creates the failure.
  const MemeServerException(this.message, {this.statusCode});

  final String message;

  /// HTTP status of the answer, `null` when there was none.
  final int? statusCode;

  @override
  String toString() => 'MemeServerException: $message';
}

/// Read access to the meme sets of a server.
abstract interface class MemeServerStore {
  /// The sets the server offers; empty when it has none.
  Future<List<MemeServerSetInfo>> catalog();

  /// The templates of the set [setId] without bytes.
  Future<MemeServerSet> loadSet(String setId);

  /// The bytes of the picture, video or poster [assetId] (a SHA-256 in hex).
  /// Kept in memory for a while; requests under way are shared.
  Future<Uint8List> asset(String assetId);

  /// The bytes of [assetId] when they are in memory already.
  Uint8List? cachedAsset(String assetId);
}

/// [MemeServerStore] over HTTP below [baseUri] (the origin of the web
/// client, optionally with a path prefix).
final class HttpMemeServerStore implements MemeServerStore {
  /// Creates the store. [client] is injectable for tests; [maxCacheBytes]
  /// bounds the pictures kept in memory (least recently used go first).
  HttpMemeServerStore(
    this.baseUri, {
    http.Client? client,
    this.maxCacheBytes = 64 * 1024 * 1024,
    this.metadataTimeout = const Duration(seconds: 20),
    this.assetTimeout = const Duration(seconds: 60),
  }) : _client = client ?? http.Client();

  /// Where the server answers `/memes/…`.
  final Uri baseUri;

  /// Most picture bytes kept in memory.
  final int maxCacheBytes;

  /// How long the catalog or a set may take.
  final Duration metadataTimeout;

  /// How long one picture may take.
  final Duration assetTimeout;

  final http.Client _client;

  /// Least recently used first.
  final _cache = <String, Uint8List>{};
  final _pending = <String, Future<Uint8List>>{};
  int _cachedBytes = 0;

  static final _assetId = RegExp(r'^[a-f0-9]{64}$');

  /// Bytes of the pictures in memory right now.
  int get cachedBytes => _cachedBytes;

  Uri _uri(String path) {
    final prefix = baseUri.path.endsWith('/')
        ? baseUri.path.substring(0, baseUri.path.length - 1)
        : baseUri.path;
    return Uri(
      scheme: baseUri.scheme,
      userInfo: baseUri.userInfo,
      host: baseUri.host,
      port: baseUri.hasPort ? baseUri.port : null,
      path: '$prefix/memes/$path',
    );
  }

  Future<http.Response> _get(Uri uri, Duration timeout) async {
    final http.Response response;
    try {
      response = await _client.get(uri).timeout(timeout);
    } on TimeoutException {
      throw const MemeServerException('Der Server antwortet nicht.');
    } on http.ClientException catch (error) {
      throw MemeServerException(error.message);
    } on Object catch (error) {
      // Socket and TLS failures of the platform client.
      throw MemeServerException('$error');
    }
    if (response.statusCode != 200) {
      throw MemeServerException(
        'HTTP ${response.statusCode}',
        statusCode: response.statusCode,
      );
    }
    return response;
  }

  Future<JsonMap> _json(Uri uri) async {
    final response = await _get(uri, metadataTimeout);
    try {
      return jsonDecode(utf8.decode(response.bodyBytes)) as JsonMap;
    } on Object {
      // E.g. the HTML page a server without meme store answers with.
      throw const MemeServerException('Unerwartete Antwort des Servers.');
    }
  }

  @override
  Future<List<MemeServerSetInfo>> catalog() async {
    final json = await _json(_uri('catalog'));
    try {
      // A newer catalog may mean something else: rather no server sets than
      // wrong ones.
      if (json['version'] != 1) {
        throw const JsonContractException('Unbekannte Katalog-Version.');
      }
      return json.readList('sets', MemeServerSetInfo.fromJson);
    } on JsonContractException catch (error) {
      throw MemeServerException(error.message);
    } on TypeError {
      throw const MemeServerException('Unerwartete Antwort des Servers.');
    }
  }

  @override
  Future<MemeServerSet> loadSet(String setId) async {
    final json = await _json(_uri('sets/${Uri.encodeComponent(setId)}'));
    final MemeServerSet set;
    try {
      set = MemeServerSet.fromJson(json);
    } on JsonContractException catch (error) {
      throw MemeServerException(error.message);
    } on TypeError {
      throw const MemeServerException('Unerwartete Antwort des Servers.');
    }
    if (set.id != setId) {
      throw const MemeServerException('Der Server lieferte ein anderes Set.');
    }
    return set;
  }

  @override
  Uint8List? cachedAsset(String assetId) {
    final bytes = _cache.remove(assetId);
    if (bytes != null) _cache[assetId] = bytes;
    return bytes;
  }

  @override
  Future<Uint8List> asset(String assetId) {
    if (cachedAsset(assetId) case final bytes?) return Future.value(bytes);
    if (!_assetId.hasMatch(assetId)) {
      return Future.error(const MemeServerException('Ungültige Bild-ID.'));
    }
    // One request per picture, however many views ask at once.
    return _pending[assetId] ??= () async {
      try {
        final response = await _get(_uri('i/$assetId'), assetTimeout);
        final bytes = response.bodyBytes;
        if (bytes.isEmpty) {
          throw const MemeServerException('Leere Antwort des Servers.');
        }
        _remember(assetId, bytes);
        return bytes;
      } finally {
        unawaited(_pending.remove(assetId));
      }
    }();
  }

  void _remember(String assetId, Uint8List bytes) {
    // A picture larger than the whole budget is handed out but not kept.
    if (bytes.length > maxCacheBytes) return;
    if (_cache.remove(assetId) case final known?) _cachedBytes -= known.length;
    _cache[assetId] = bytes;
    _cachedBytes += bytes.length;
    while (_cachedBytes > maxCacheBytes && _cache.length > 1) {
      _cachedBytes -= _cache.remove(_cache.keys.first)!.length;
    }
  }

  /// Drops the pictures in memory and closes the connection.
  void close() {
    _cache.clear();
    _cachedBytes = 0;
    _client.close();
  }
}

/// Whether the set [ref] of a quiz is played from the server, given the
/// version the server's catalog lists for its id ([serverVersionId], `null`
/// when the server does not have the set).
///
/// A quiz stores no "this is a server set" mark (no schema change); the host
/// decides here when hosting. The server wins when it has exactly the
/// version the quiz names, because then no device needs the set (devices
/// that hold the pictures anyway still use their own copy). It also wins
/// when this device cannot play the named version itself: the quiz then
/// follows the server's current version, as local quizzes follow local
/// sets. Only a set this device holds in the named version while the server
/// has another one stays local.
bool memeSetPlaysFromServer(
  MemeSetRef ref,
  MemeLibrary library,
  String? serverVersionId,
) =>
    serverVersionId != null &&
    (serverVersionId == ref.versionId || !library.has(ref));

/// The lobby state of a Meme-Party with [format]: the templates of local
/// sets from [library], the templates of server sets from [serverSets] (by
/// set id, loaded when hosting starts), and which sets are server sets
/// ([memeSetPlaysFromServer]). A template that is in both keeps the boxes of
/// this device's library.
MemeState memePartyState(
  MemeFormat format,
  MemeLibrary library, {
  Map<String, MemeServerSet> serverSets = const {},
}) {
  final templates = <String, MemeImage>{};
  final fromServer = <MemeSetRef>[];
  final setSizes = <String, int>{};
  for (final ref in format.sets) {
    final before = templates.length;
    final server = serverSets[ref.id];
    if (server != null &&
        memeSetPlaysFromServer(ref, library, server.versionId)) {
      fromServer.add(server.ref);
      for (final image in server.images) {
        templates.putIfAbsent(
          image.id,
          () => library.images[image.id] ?? image,
        );
      }
    } else if (library.sets[ref.id] case final set?) {
      for (final image in library.imagesOf(set)) {
        templates[image.id] = image;
      }
    }
    setSizes[ref.id] = templates.length - before;
  }
  return MemeState.start(
    format,
    templates.values,
    serverSets: fromServer,
    setSizes: setSizes,
  );
}
