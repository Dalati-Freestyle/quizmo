/// The fixed meme sets of a server for an installed app that has their key
/// (#228): everything comes as encrypted blocks and is opened here.
///
/// The web app must never contain this file, see [LibraryKey].
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../crypto/library_key.dart';
import '../crypto/media_vault.dart';
import '../crypto/streaming_aead.dart' show DamagedDataException;
import '../data/background.dart';
import '../data/meme_store_writer.dart';
import '../models/json.dart';
import '../models/media_attachment.dart';
import 'meme_server_store.dart';
import 'relay_access.dart';

/// [MemeServerStore] over the server's fixed blocks (`/blocks/<id>`).
final class SealedMemeStore implements MemeServerStore {
  /// Creates the store. [newest] is the highest catalog number this device
  /// has seen; [onNewer] gets a higher one. [maxCacheBytes] bounds the
  /// pictures in memory (least recently used go first).
  SealedMemeStore({
    required this.access,
    required this.key,
    this.newest = 0,
    this.onNewer,
    http.Client? client,
    this.maxCacheBytes = 64 * 1024 * 1024,
    this.metadataTimeout = const Duration(seconds: 10),
    this.assetTimeout = const Duration(seconds: 60),
  }) : _client = client ?? http.Client();

  /// The server and its sign-in.
  final RelayAccess access;

  /// Opens the blocks.
  final LibraryKey key;

  /// See the constructor.
  int newest;

  /// See the constructor.
  final void Function(int number)? onNewer;

  /// Most picture bytes kept in memory.
  final int maxCacheBytes;

  /// How long the catalog or a set may take.
  final Duration metadataTimeout;

  /// How long one picture may take.
  final Duration assetTimeout;

  final http.Client _client;

  /// SHA-256 of the set files by set id, from the catalog.
  final _setHashes = <String, String>{};

  /// Least recently used first.
  final _cache = <String, Uint8List>{};
  final _pending = <String, Future<Uint8List>>{};
  int _cachedBytes = 0;

  /// Bytes of the pictures in memory right now.
  int get cachedBytes => _cachedBytes;

  Future<Uint8List> _block(String id, Duration timeout) async {
    final http.Response response;
    try {
      final request =
          http.Request('GET', access.origin.replace(path: '/blocks/$id'))
            // A sign-in page is no block.
            ..followRedirects = false
            ..headers.addAll(access.headers);
      response = await http.Response.fromStream(await _client.send(request))
          .timeout(timeout);
    } on Object {
      throw const MemeServerException('Der Server ist nicht erreichbar.');
    }
    return switch (response.statusCode) {
      200 => response.bodyBytes,
      404 => throw const MemeServerException(
        'Auf dem Server liegt nichts zu diesem Schlüssel.',
        statusCode: 404,
      ),
      >= 300 && < 400 || 401 || 403 => throw MemeServerException(
        'Der Server verlangt eine Anmeldung.',
        statusCode: response.statusCode,
      ),
      final status => throw MemeServerException(
        'Unerwartete Antwort des Servers.',
        statusCode: status,
      ),
    };
  }

  static const _damaged = MemeServerException(
    'Unerwartete Antwort des Servers.',
  );

  @override
  Future<List<MemeServerSetInfo>> catalog() async {
    final id = await key.catalogBlock();
    final block = await _block(id, metadataTimeout);
    final MemeStoreCatalog catalog;
    try {
      catalog = MemeStoreCatalog.decode(
        utf8.decode(await _open(key, id, block)),
      );
    } on DamagedDataException {
      throw _damaged;
    } on MemeStoreException {
      throw const MemeServerException(
        'Die Sets auf dem Server brauchen ein neueres Quizmo.',
      );
    }
    if (catalog.number < newest) {
      throw const MemeServerException(
        'Der Server liefert eine ältere Liste der Sets als früher.',
      );
    }
    if (catalog.number > newest) {
      newest = catalog.number;
      onNewer?.call(newest);
    }
    _setHashes
      ..clear()
      ..addEntries([
        for (final set in catalog.sets) MapEntry(set.id, set.hash),
      ]);
    return [
      for (final set in catalog.sets)
        MemeServerSetInfo(
          id: set.id,
          versionId: set.versionId,
          name: set.name,
          count: set.count,
        ),
    ];
  }

  @override
  Future<MemeServerSet> loadSet(String setId) async {
    if (!_setHashes.containsKey(setId)) await catalog();
    final hash = _setHashes[setId];
    if (hash == null) {
      throw const MemeServerException('Der Server hat dieses Set nicht.');
    }
    final id = await key.setBlock(hash);
    final block = await _block(id, metadataTimeout);
    try {
      final bytes = await _open(key, id, block);
      if (sha256.convert(bytes).toString() != hash) throw _damaged;
      return MemeServerSet.fromJson(jsonDecode(utf8.decode(bytes)) as JsonMap);
    } on MemeServerException {
      rethrow;
    } on Object {
      throw _damaged;
    }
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
    // One request per picture, however many views ask at once.
    return _pending[assetId] ??= () async {
      try {
        // Which file it is follows from the id alone; its kind is not asked.
        final grant = await key.grantFor(assetId, '');
        final block = await _block(grant.blockId, assetTimeout);
        final Uint8List bytes;
        try {
          bytes = await _openGrant(grant, block);
        } on DamagedDataException {
          throw _damaged;
        }
        _remember(assetId, bytes);
        return bytes;
      } finally {
        unawaited(_pending.remove(assetId));
      }
    }();
  }

  @override
  Future<BlockGrant?> grantOf(MediaAsset asset, Uri server) async =>
      server.origin == access.origin.origin
      ? key.grantFor(asset.id, asset.mimeType)
      : null;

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

Future<Uint8List> _open(LibraryKey key, String id, Uint8List block) =>
    runInBackground(() => key.open(id, block));

Future<Uint8List> _openGrant(BlockGrant grant, Uint8List block) =>
    runInBackground(() => grant.open(block));
