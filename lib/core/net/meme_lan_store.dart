/// Meme pictures from the LAN host: a player's device without the party's sets
/// (experimental, #211) or a TV (#192) loads single pictures by id from the
/// host it plays with (`/api/memes/picture/<sha256>`). Every picture is
/// checked against its id, kept in a byte-bounded memory cache and, where the
/// device allows it, in a disk cache ([MemePictureDisk]) that survives a
/// reload of the page until the party ends.
library;

import 'dart:async';
import 'dart:collection' show Queue;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../crypto/media_vault.dart';
import '../models/media_attachment.dart';
import 'block_grants.dart';
import 'meme_server_store.dart';

/// A device's disk cache for pictures of one party.
abstract interface class MemePictureDisk {
  /// Opens the cache for [party]; pictures of another party are removed.
  Future<void> open(String party);

  /// The bytes of [id], or `null`.
  Future<Uint8List?> read(String id);

  /// Keeps [bytes] as [id]; may drop the oldest pictures to stay small.
  Future<void> write(String id, Uint8List bytes);

  /// Removes every picture.
  Future<void> clear();
}

/// What a store did, for the performance analysis.
final class MemeLanStats {
  /// Pictures served from memory.
  int fromMemory = 0;

  /// Pictures read from the disk cache.
  int fromDisk = 0;

  /// Pictures loaded from the host.
  int fromHost = 0;

  /// Bytes loaded from the host.
  int hostBytes = 0;

  /// Milliseconds the host loads took, one entry per picture.
  final List<int> hostMillis = [];

  /// Requests the host answered with "wait" (too many at once).
  int throttled = 0;

  /// Loads that failed for good.
  int failures = 0;

  /// Pictures that were ready when a view showed them.
  int shownReady = 0;

  /// Milliseconds a view waited, one entry per picture that was not ready.
  final List<int> shownWaitMillis = [];

  /// A view showed a picture after [waited] (zero: it was ready).
  void shown(Duration waited) {
    if (waited == Duration.zero) {
      shownReady++;
    } else {
      shownWaitMillis.add(waited.inMilliseconds);
    }
  }

  /// The numbers as a plain map.
  Map<String, Object> toJson() => {
    'fromMemory': fromMemory,
    'fromDisk': fromDisk,
    'fromHost': fromHost,
    'hostBytes': hostBytes,
    'hostMillis': hostMillis,
    'throttled': throttled,
    'failures': failures,
    'shownReady': shownReady,
    'shownWaitMillis': shownWaitMillis,
  };
}

/// [MemeServerStore] over the LAN host's picture route.
final class LanMemeStore implements MemeServerStore {
  /// Creates the store for the host at [host]; [credential] gives the
  /// player's `<id>:<resume token>` (or a TV's read credential, in the
  /// [credentialHeader] `x-quizmo-tv`) at the moment of each request.
  LanMemeStore(
    Uri host, {
    required this.credential,
    this.credentialHeader = 'x-quizmo-player',
    this.grants,
    this.disk,
    http.Client? client,
    this.maxCacheBytes = 48 * 1024 * 1024,
    this.parallel = 3,
    this.timeout = const Duration(seconds: 60),
  }) : _room = host,
       _base = Uri(scheme: host.scheme, host: host.host, port: host.port),
       _client = client ?? http.Client();

  final Uri _room;
  final Uri _base;
  final http.Client _client;

  /// `<playerId>:<resume token>`, asked for every request.
  final String? Function() credential;

  /// In an encrypted room (#228) the pictures come from the server's block
  /// store instead: the host's grants say which block and open it.
  final BlockGrants? grants;

  /// The header the [credential] goes into.
  final String credentialHeader;

  /// The disk cache, if this device keeps pictures.
  final MemePictureDisk? disk;

  /// Bytes kept in memory (least recently used go first).
  final int maxCacheBytes;

  /// Requests to the host at the same time (the host allows 3 per player).
  final int parallel;

  /// How long one picture may take.
  final Duration timeout;

  /// What this store did.
  final MemeLanStats stats = MemeLanStats();

  final _memory = <String, Uint8List>{};
  int _memoryBytes = 0;
  final _loading = <String, Future<Uint8List>>{};
  int _running = 0;
  final _waiting = Queue<Completer<void>>();
  bool _closed = false;

  static final _assetId = RegExp(r'^[0-9a-f]{64}$');

  @override
  Future<List<MemeServerSetInfo>> catalog() async => const [];

  @override
  Future<MemeServerSet> loadSet(String setId) =>
      Future.error(const MemeServerException('Kein Server mit Meme-Sets.'));

  @override
  Future<BlockGrant?> grantOf(MediaAsset asset, Uri server) async => null;

  @override
  Uint8List? cachedAsset(String assetId) {
    final bytes = _memory.remove(assetId);
    if (bytes == null) return null;
    _memory[assetId] = bytes;
    return bytes;
  }

  @override
  Future<Uint8List> asset(String assetId) {
    if (cachedAsset(assetId) case final bytes?) {
      stats.fromMemory++;
      return Future.value(bytes);
    }
    // A block, not an arrow: `remove` returns this very future, and
    // `whenComplete` would wait for it forever.
    return _loading[assetId] ??= _load(assetId).whenComplete(() {
      _loading.remove(assetId);
    });
  }

  /// Loads [ids] in the background, in order (what the device needs next);
  /// failures are left to the view, which tries again when it shows them.
  Future<void> prefetch(Iterable<String> ids) async {
    for (final id in ids) {
      if (_closed) return;
      try {
        await asset(id);
      } on Object {
        // Shown with a retry when the picture comes up.
      }
    }
  }

  Future<Uint8List> _load(String id) async {
    if (!_assetId.hasMatch(id)) {
      throw const MemeServerException('Ungültige Bild-ID.');
    }
    final disk = this.disk;
    if (disk != null) {
      try {
        final stored = await disk.read(id);
        if (stored != null && sha256.convert(stored).toString() == id) {
          stats.fromDisk++;
          _remember(id, stored);
          return stored;
        }
      } on Object {
        // A broken cache only costs the download.
      }
    }
    if (grants case final grants?) {
      // Without a place in the queue: the host may still be uploading.
      if (await grants.of(id, timeout: timeout) == null) {
        stats.failures++;
        throw const MemeServerException('Das Bild ist noch nicht da.');
      }
    }
    final bytes = await _fromHost(id);
    _remember(id, bytes);
    if (disk != null) {
      unawaited(disk.write(id, bytes).catchError((Object _) {}));
    }
    return bytes;
  }

  Future<Uint8List> _fromHost(String id) async {
    await _slot();
    final watch = Stopwatch()..start();
    try {
      for (var attempt = 0; ; attempt++) {
        if (_closed) throw const MemeServerException('Beendet.');
        final http.Response response;
        try {
          response = await _request(id).timeout(timeout);
        } on Object catch (error) {
          if (attempt < 2) {
            await Future<void>.delayed(Duration(milliseconds: 400 << attempt));
            continue;
          }
          stats.failures++;
          throw MemeServerException('Der Host ist nicht erreichbar ($error).');
        }
        if (response.statusCode == 429 && attempt < 20) {
          stats.throttled++;
          await Future<void>.delayed(const Duration(milliseconds: 500));
          continue;
        }
        if (response.statusCode != 200) {
          stats.failures++;
          throw MemeServerException(
            'Der Host gibt das Bild nicht heraus (${response.statusCode}).',
          );
        }
        final bytes = response.bodyBytes;
        if (sha256.convert(bytes).toString() != id) {
          stats.failures++;
          throw const MemeServerException('Das Bild kam beschädigt an.');
        }
        stats.fromHost++;
        stats.hostBytes += bytes.length;
        stats.hostMillis.add(watch.elapsedMilliseconds);
        return bytes;
      }
    } finally {
      _release();
    }
  }

  Future<http.Response> _request(String id) async {
    final grants = this.grants;
    if (grants == null) {
      return _client.get(
        _base.replace(path: '/api/memes/picture/$id'),
        headers: {credentialHeader: ?credential()},
      );
    }
    final grant = await grants.of(id, timeout: timeout);
    if (grant == null) throw const MemeServerException('Keine Freigabe.');
    return http.Response.bytes(await loadBlock(_client, _room, grant), 200);
  }

  Future<void> _slot() async {
    if (_running < parallel) {
      _running++;
      return;
    }
    final turn = Completer<void>();
    _waiting.add(turn);
    await turn.future;
  }

  void _release() {
    if (_waiting.isNotEmpty) {
      _waiting.removeFirst().complete();
    } else {
      _running--;
    }
  }

  void _remember(String id, Uint8List bytes) {
    final old = _memory.remove(id);
    if (old != null) _memoryBytes -= old.length;
    _memory[id] = bytes;
    _memoryBytes += bytes.length;
    // The newest stays even when it alone is larger than the limit.
    while (_memoryBytes > maxCacheBytes && _memory.length > 1) {
      final oldest = _memory.keys.first;
      _memoryBytes -= _memory.remove(oldest)!.length;
    }
  }

  /// Ends the store; with [clearDisk] the disk cache is emptied (the party
  /// is over).
  Future<void> close({bool clearDisk = false}) async {
    if (_closed) return;
    _closed = true;
    _client.close();
    _memory.clear();
    _memoryBytes = 0;
    if (clearDisk) {
      try {
        await disk?.clear();
      } on Object {
        // Removed at the next start.
      }
    }
  }
}
