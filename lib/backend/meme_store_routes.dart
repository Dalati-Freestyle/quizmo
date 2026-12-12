/// Server-hosted meme sets: the relay serves the templates of a store on disk
/// (`<QUIZMO_DATA_DIR>/memes`), one picture per request, so a large set never
/// has to be imported on every device.
///
/// The store is written by `tool/import_meme_store.dart` and only read here:
///
/// * `catalog.json`: the list of sets,
/// * `sets/<setId>.json`: one set with its pictures and text boxes,
/// * `i/<assetId>`: the unchanged bytes of one picture, video or poster,
///   named by their lowercase hex SHA-256.
///
/// Nothing is ever read into memory as a whole: every body is streamed from
/// the file in pieces (the container has a memory limit far below a set).
/// Access control is the reverse proxy's business (`Caddyfile.basic-auth`),
/// like for the rest of the relay.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:shelf/shelf.dart';

final class MemeStoreRoutes {
  const MemeStoreRoutes(this.directory);

  /// The store (`<data dir>/memes`); `null` or a missing directory is an
  /// empty store.
  final Directory? directory;

  /// What `/memes/catalog` answers without a store.
  static const emptyCatalog = '{"version":1,"sets":[]}';

  static const _jsonHeaders = {
    'content-type': 'application/json; charset=utf-8',
    'cache-control': 'no-cache',
  };

  static final _setId = RegExp(r'^[A-Za-z0-9_-]{1,64}$');
  static final _assetId = RegExp(r'^[0-9a-f]{64}$');
  static final _range = RegExp(r'^bytes=(\d*)-(\d*)$');

  /// Bytes read from disk per piece of a streamed body.
  static const _chunkBytes = 64 * 1024;

  /// Answers every request below `/memes/`. Ids are checked against a fixed
  /// pattern before they become part of a file name, so no request can leave
  /// the store.
  Future<Response> handle(Request request) async {
    if (request.method != 'GET' && request.method != 'HEAD') {
      return Response(405, headers: {'allow': 'GET, HEAD'});
    }
    return switch (request.url.pathSegments) {
      ['memes', 'catalog'] =>
        await _json(request, 'catalog.json') ??
            _body(request, emptyCatalog, _jsonHeaders),
      ['memes', 'sets', final id] when _setId.hasMatch(id) =>
        await _json(request, 'sets/$id.json') ?? _notFound(),
      ['memes', 'i', final id] when _assetId.hasMatch(id) =>
        await _asset(request, id) ?? _notFound(),
      _ => _notFound(),
    };
  }

  Response _notFound() => Response.notFound('Not found');

  Response _body(Request request, String body, Map<String, String> headers) =>
      Response.ok(
        request.method == 'HEAD' ? null : body,
        headers: {...headers, 'content-length': '${body.length}'},
      );

  /// Opens a file of the store, or `null` when it does not exist. [name] is
  /// built from checked ids only, never from raw path input.
  Future<RandomAccessFile?> _open(String name) async {
    final root = directory;
    if (root == null) return null;
    final path = '${root.path}/$name';
    try {
      if (await FileSystemEntity.type(path) != FileSystemEntityType.file) {
        return null;
      }
      return await File(path).open();
    } on FileSystemException {
      return null;
    }
  }

  Future<Response?> _json(Request request, String name) async {
    final file = await _open(name);
    if (file == null) return null;
    try {
      final length = await file.length();
      final headers = {..._jsonHeaders, 'content-length': '$length'};
      if (request.method == 'HEAD') {
        await file.close();
        return Response.ok(null, headers: headers);
      }
      return Response.ok(_stream(file, 0, length), headers: headers);
    } on FileSystemException {
      await _close(file);
      return null;
    }
  }

  Future<Response?> _asset(Request request, String id) async {
    final file = await _open('i/$id');
    if (file == null) return null;
    var streaming = false;
    try {
      final length = await file.length();
      final etag = '"$id"';
      final cacheHeaders = {
        // The id is the hash of the bytes, so they can never change. Private:
        // the store sits behind the proxy's login.
        'cache-control': 'private, max-age=31536000, immutable',
        'etag': etag,
      };
      if (_matches(request.headers['if-none-match'], etag)) {
        return Response.notModified(headers: cacheHeaders);
      }
      final headers = {
        ...cacheHeaders,
        'content-type': sniffMemeContentType(await file.read(16)),
        'accept-ranges': 'bytes',
        'content-length': '$length',
      };
      // HEAD ignores Range, like the media routes.
      if (request.method == 'HEAD') return Response.ok(null, headers: headers);
      final ifRange = request.headers['if-range'];
      final range = ifRange == null || ifRange.trim() == etag
          ? _parseRange(request.headers['range'], length)
          : null;
      switch (range) {
        case null:
          streaming = true;
          return Response.ok(_stream(file, 0, length), headers: headers);
        case (start: final start, end: final end) when end < start:
          // Marked by `_parseRange` as outside the file.
          return Response(
            416,
            headers: {
              ...headers,
              'content-range': 'bytes */$length',
              'content-length': '0',
            },
          );
        case (start: final start, end: final end):
          streaming = true;
          return Response(
            206,
            body: _stream(file, start, end - start + 1),
            headers: {
              ...headers,
              'content-range': 'bytes $start-$end/$length',
              'content-length': '${end - start + 1}',
            },
          );
      }
    } on FileSystemException {
      return null;
    } finally {
      if (!streaming) await _close(file);
    }
  }

  /// Whether an `If-None-Match` header names [etag] (weak comparison).
  static bool _matches(String? header, String etag) {
    if (header == null) return false;
    return header.split(',').map((value) => value.trim()).any((value) {
      return value == '*' ||
          (value.startsWith('W/') ? value.substring(2) : value) == etag;
    });
  }

  /// The single byte range a `Range` header asks for.
  ///
  /// `null` means "send everything": no header, a header that is not one
  /// well-formed byte range (several ranges are not supported), which a
  /// server ignores. A range with `end < start` cannot be satisfied (416).
  static ({int start, int end})? _parseRange(String? header, int length) {
    if (header == null) return null;
    final match = _range.firstMatch(header.trim());
    if (match == null) return null;
    final first = match[1]!.isEmpty ? null : int.tryParse(match[1]!);
    final last = match[2]!.isEmpty ? null : int.tryParse(match[2]!);
    const unsatisfiable = (start: 0, end: -1);
    if (first == null) {
      // `bytes=-n`: the last n bytes.
      if (last == null) return null;
      if (last == 0 || length == 0) return unsatisfiable;
      return (start: last >= length ? 0 : length - last, end: length - 1);
    }
    if (match[2]!.isNotEmpty && (last == null || last < first)) return null;
    if (first >= length) return unsatisfiable;
    return (
      start: first,
      end: last == null || last >= length ? length - 1 : last,
    );
  }

  /// [count] bytes of [file] from [start], read piece by piece; closes the
  /// file when the body is sent or the client went away.
  static Stream<List<int>> _stream(
    RandomAccessFile file,
    int start,
    int count,
  ) async* {
    try {
      await file.setPosition(start);
      var left = count;
      while (left > 0) {
        final chunk = await file.read(left < _chunkBytes ? left : _chunkBytes);
        if (chunk.isEmpty) break;
        left -= chunk.length;
        // Release the file before the last piece leaves, not some time
        // after the client already has the whole body.
        if (left <= 0) await _close(file);
        yield chunk;
      }
    } finally {
      await _close(file);
    }
  }

  static Future<void> _close(RandomAccessFile file) async {
    try {
      await file.close();
    } on FileSystemException {
      // Already closed or gone; nothing left to release.
    }
  }
}

/// The content type of a meme asset, told from its first bytes (the store
/// keeps no file extensions). Unknown content is `application/octet-stream`.
String sniffMemeContentType(Uint8List head) {
  bool at(int offset, List<int> bytes) {
    if (head.length < offset + bytes.length) return false;
    for (var i = 0; i < bytes.length; i++) {
      if (head[offset + i] != bytes[i]) return false;
    }
    return true;
  }

  if (at(0, const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) {
    return 'image/png';
  }
  if (at(0, const [0xFF, 0xD8, 0xFF])) return 'image/jpeg';
  // "GIF87a" / "GIF89a"
  if (at(0, const [0x47, 0x49, 0x46, 0x38]) &&
      (at(4, const [0x37, 0x61]) || at(4, const [0x39, 0x61]))) {
    return 'image/gif';
  }
  // "RIFF" <size> "WEBP"
  if (at(0, const [0x52, 0x49, 0x46, 0x46]) &&
      at(8, const [0x57, 0x45, 0x42, 0x50])) {
    return 'image/webp';
  }
  // <box size> "ftyp"
  if (at(4, const [0x66, 0x74, 0x79, 0x70])) return 'video/mp4';
  return 'application/octet-stream';
}
