import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../models/media_attachment.dart';
import 'media_preloader.dart';
import 'relay_access.dart';
import 'room_keys.dart';
import 'sealed_media.dart';
import 'session_uri.dart';

Uri sessionMediaUri(Uri base, MediaAsset asset) => base.replace(
  path: '${sessionUri(base).path}${asset.route}',
  queryParameters: {'access': ?base.queryParameters['access']},
  fragment: '',
);

/// Fetches the bytes [start] to [end] of [asset] from the session at [base]:
/// in an encrypted room (#228) with a request and an answer the server
/// cannot read, everywhere else as an ordinary range request.
Future<http.StreamedResponse> fetchSessionMedia(
  http.Client client,
  Uri base,
  MediaAsset asset, {
  required int start,
  required int end,
}) async {
  final key = RoomKeys.of(base);
  if (key == null) {
    return client.send(
      http.Request('GET', sessionMediaUri(base, asset))
        ..headers.addAll(RelaySignIns.headersFor(base))
        ..headers['range'] = 'bytes=$start-$end',
    );
  }
  final request = await SealedMediaRequest.create(
    key,
    asset: asset.id,
    token: base.queryParameters['access'],
    start: start,
    end: end,
  );
  final response = await client.get(
    base.replace(
      path: '${sessionUri(base).path}/api/media/${request.nonce}',
      queryParameters: {'access': request.sealed},
      fragment: '',
    ),
    headers: RelaySignIns.headersFor(base),
  );
  if (response.statusCode != 200) {
    return http.StreamedResponse(const Stream.empty(), response.statusCode);
  }
  final answer = await request.open(response.bodyBytes);
  return http.StreamedResponse(
    Stream.value(answer.bytes),
    answer.status,
    contentLength: answer.bytes.length,
    headers: {'content-range': ?answer.contentRange},
  );
}

final class MediaDownloadProgress {
  const MediaDownloadProgress(this.received, this.total);
  final int received;
  final int? total;
  double? get fraction =>
      total == null || total == 0 ? null : (received / total!).clamp(0, 1);
}

/// An in-memory LRU owned by one admitted session, never shared across rooms.
final class SessionMediaCache {
  SessionMediaCache({
    required this.baseUri,
    this.maxBytes = 60 * 1024 * 1024,
    this.timeout = const Duration(seconds: 30),
    this.preloader,
    http.Client Function()? createClient,
  }) : _createClient = createClient ?? http.Client.new;

  final Uri baseUri;

  /// Media preloaded in the lobby; asked before anything is downloaded.
  final MediaPreloader? preloader;
  final int maxBytes;
  final Duration timeout;
  final http.Client Function() _createClient;
  final _assets = <String, MediaAsset>{};
  final _pending = <String, Future<MediaAsset>>{};
  final _clients = <http.Client>{};
  final _waiting = Queue<Completer<void>>();
  final _progress = <String, MediaDownloadProgress>{};
  final _updates = StreamController<void>.broadcast();
  int _bytes = 0;
  int _activeDownloads = 0;
  bool _closed = false;

  Stream<void> get updates => _updates.stream;
  MediaDownloadProgress? progress(String id) => _progress[id];

  Future<MediaAsset> load(MediaAsset asset) {
    if (_closed) return Future.error(StateError('Media session closed.'));
    if (asset.hasData) return Future.value(asset);
    final cached = _assets.remove(asset.id);
    if (cached != null) {
      _assets[asset.id] = cached;
      return Future.value(cached);
    }
    return _pending.putIfAbsent(asset.id, () async {
      try {
        if (await preloader?.take(asset) case final preloaded?) {
          if (_closed) throw StateError('Media session closed.');
          _remember(preloaded);
          return preloaded;
        }
        await _acquireDownload();
        try {
          if (_closed) throw StateError('Media session closed.');
          return await _download(asset);
        } finally {
          if (_waiting.isNotEmpty) {
            _waiting.removeFirst().complete();
          } else {
            _activeDownloads--;
          }
        }
      } finally {
        _pending.remove(asset.id);
        _progress.remove(asset.id);
      }
    });
  }

  Future<void> _acquireDownload() async {
    if (_activeDownloads < 4) {
      _activeDownloads++;
      return;
    }
    final ready = Completer<void>();
    _waiting.add(ready);
    try {
      await ready.future.timeout(timeout);
    } finally {
      _waiting.remove(ready);
    }
  }

  Future<MediaAsset> _download(MediaAsset asset) async {
    final client = _createClient();
    _clients.add(client);
    var active = true;
    try {
      final loaded = await (() async {
        // Assets have no size limit, so they arrive in ranges: the internet
        // relay carries at most [mediaChunkBytes] per round trip. A server
        // without range support answers 200 with the whole file instead.
        final builder = BytesBuilder(copy: false);
        int? total;
        // Every range has [timeout] to arrive, so a large asset may take
        // longer as a whole while a stalled transfer still fails.
        Future<bool> fetchRange() async {
          final start = builder.length;
          final response = await fetchSessionMedia(
            client,
            baseUri,
            asset,
            start: start,
            end: start + mediaChunkBytes - 1,
          );
          final bool partial;
          if (response.statusCode == 206) {
            final range = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$')
                .firstMatch(response.headers['content-range'] ?? '');
            final size = range == null ? null : int.parse(range[3]!);
            if (range == null ||
                int.parse(range[1]!) != start ||
                total != null && total != size ||
                response.contentLength != null &&
                    response.contentLength !=
                        int.parse(range[2]!) - start + 1) {
              throw const FormatException(
                'Incomplete or damaged media download.',
              );
            }
            total = size;
            partial = true;
          } else if (response.statusCode == 200 && start == 0) {
            total = response.contentLength;
            partial = false;
          } else {
            throw StateError('Media download: HTTP ${response.statusCode}.');
          }
          if (total != null && total! <= 0) {
            throw const FormatException('Empty media download.');
          }
          await for (final chunk in response.stream) {
            if (_closed || !active) {
              throw StateError('Media download cancelled.');
            }
            builder.add(chunk);
            if (total != null && builder.length > total!) {
              throw const FormatException(
                'Incomplete or damaged media download.',
              );
            }
            _progress[asset.id] = MediaDownloadProgress(builder.length, total);
            _updates.add(null);
          }
          if (_closed || !active) throw StateError('Media download cancelled.');
          if (!partial || builder.length == total) return false;
          if (builder.length == start) {
            throw const FormatException(
              'Incomplete or damaged media download.',
            );
          }
          return true;
        }

        while (await fetchRange().timeout(timeout)) {}
        final bytes = builder.takeBytes();
        if (bytes.isEmpty ||
            total != null && total != bytes.length ||
            sha256.convert(bytes).toString() != asset.id) {
          throw const FormatException('Incomplete or damaged media download.');
        }
        final loaded = MediaAsset(
          id: asset.id,
          mimeType: asset.mimeType,
          data: base64Encode(bytes),
        );
        _remember(loaded);
        return loaded;
      })();
      if (_closed) throw StateError('Media session closed.');
      return loaded;
    } finally {
      active = false;
      client.close();
      _clients.remove(client);
    }
  }

  /// Keeps [loaded] in the LRU, evicting the oldest entries.
  void _remember(MediaAsset loaded) {
    if (_closed || loaded.data!.length > maxBytes) return;
    while (_assets.isNotEmpty && _bytes + loaded.data!.length > maxBytes) {
      _bytes -= _assets.remove(_assets.keys.first)!.data!.length;
    }
    _assets[loaded.id] = loaded;
    _bytes += loaded.data!.length;
  }

  void dispose() {
    if (_closed) return;
    _closed = true;
    for (final ready in _waiting) {
      ready.completeError(StateError('Media session closed.'));
    }
    _waiting.clear();
    for (final client in _clients) {
      client.close();
    }
    _assets.clear();
    _progress.clear();
    _bytes = 0;
    unawaited(_updates.close());
  }
}
