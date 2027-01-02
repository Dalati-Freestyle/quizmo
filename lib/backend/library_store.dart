/// Writing the fixed meme sets of this server (#260): whoever has a write
/// token stores, replaces and removes encrypted blocks in the folder that
/// [FixedBlocks] serves. The server still has no key: it neither learns what a
/// block holds nor which blocks belong together.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:shelf/shelf.dart';

import '../core/crypto/media_vault.dart' show isBlockId;
import 'block_files.dart';

/// Who may write: one token per device and bot, so that a single one can be
/// taken back.
final class LibraryWriters {
  LibraryWriters._(this._hashes);

  /// Reads `QUIZMO_LIBRARY_TOKENS` (`laptop:<token>,bot:<token>`); `null` when
  /// it is not set. A mistake stops the start instead of leaving the door
  /// open or shut without a word. Never prints a token.
  static LibraryWriters? fromSetting(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    final hashes = <String, List<int>>{};
    for (final part in value.split(',')) {
      if (part.trim().isEmpty) continue;
      final match = _entry.firstMatch(part.trim());
      if (match == null) {
        throw ArgumentError(
          'QUIZMO_LIBRARY_TOKENS must look like "laptop:<token>,bot:<token>", '
          'every token with at least $_minLength letters, digits, "-" or "_".',
        );
      }
      if (hashes.containsKey(match[1])) {
        throw ArgumentError('QUIZMO_LIBRARY_TOKENS names "${match[1]}" twice.');
      }
      hashes[match[1]!] = _hash(match[2]!);
    }
    return hashes.isEmpty ? null : LibraryWriters._(hashes);
  }

  static const _minLength = 32;
  static final _entry = RegExp(
    '^([A-Za-z0-9_-]{1,40}):([A-Za-z0-9_-]{$_minLength,200})\$',
  );

  static List<int> _hash(String token) =>
      sha256.convert(utf8.encode(token)).bytes;

  final Map<String, List<int>> _hashes;

  /// Names of the writers.
  Iterable<String> get names => _hashes.keys;

  /// Whether the header [authorization] carries one of the tokens. Takes the
  /// same time for every wrong one.
  bool allows(String? authorization) {
    const scheme = 'Bearer ';
    if (authorization == null || !authorization.startsWith(scheme)) {
      return false;
    }
    final asked = _hash(authorization.substring(scheme.length).trim());
    var found = false;
    for (final known in _hashes.values) {
      var difference = 0;
      for (var i = 0; i < known.length; i++) {
        difference |= known[i] ^ asked[i];
      }
      if (difference == 0) found = true;
    }
    return found;
  }
}

/// A reason not to store what is sent.
final class _Refused implements Exception {
  const _Refused(this.status);
  final int status;
}

/// Answers `/library/…` for [writers].
///
/// Blocks are written in one step and never changed by halves. A replaced
/// block (only the list of the sets ever is) leaves its last versions in
/// `versions/`. A removed one goes only after [grace]: until then it is gone
/// for writers, but a running game still gets it from [FixedBlocks].
final class LibraryStore {
  /// Creates the store over [directory].
  LibraryStore(
    this.directory, {
    required this.writers,
    this.maxTotalBytes = defaultGigabytes * 1024 * 1024 * 1024,
    this.maxBlockBytes = 200 * 1024 * 1024,
    this.grace = const Duration(hours: 24),
    this.now = DateTime.now,
  });

  /// Space for all sets together, unless `QUIZMO_LIBRARY_GB` says otherwise.
  static const defaultGigabytes = 10;

  /// Reads `QUIZMO_LIBRARY_GB` into bytes; a mistake stops the start.
  static int bytesFromSetting(String? value) {
    if (value == null || value.trim().isEmpty) {
      return defaultGigabytes * 1024 * 1024 * 1024;
    }
    final gigabytes = int.tryParse(value.trim());
    if (gigabytes == null || gigabytes < 1 || gigabytes > 10000) {
      throw ArgumentError('QUIZMO_LIBRARY_GB must be from 1 to 10000.');
    }
    return gigabytes * 1024 * 1024 * 1024;
  }

  final Directory directory;
  final LibraryWriters writers;
  final int maxTotalBytes;
  final int maxBlockBytes;
  final Duration grace;
  final DateTime Function() now;

  /// Old versions kept of a replaced block.
  static const _keptVersions = 20;

  /// Largest block that is answered from memory, in one consistent piece.
  static const _inMemory = 8 * 1024 * 1024;

  /// Wrong tokens per minute before the answers stop.
  static const _maxFailures = 60;

  var _failures = 0;
  DateTime _failuresSince = DateTime(0);
  var _pendingNumber = 0;

  /// Bytes of uploads under way, so that many at once keep the limit too.
  var _reserved = 0;

  /// Changes of the folder happen one after the other.
  Future<void> _line = Future.value();

  Future<T> _alone<T>(Future<T> Function() action) {
    final result = _line.then((_) => action());
    _line = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  File _file(String id) => File('${directory.path}/$id');
  File _mark(String id) => File('${directory.path}/deleted/$id');

  /// Removes what interrupted uploads left behind and what is due.
  Future<void> open() async {
    await directory.create(recursive: true);
    await for (final entry in directory.list()) {
      if (entry is File && entry.path.endsWith(_pendingSuffix)) {
        await entry.delete();
      }
    }
    await sweep();
  }

  static const _pendingSuffix = '.upload';

  /// Answers the request for the block [id]; an empty one is the whole store.
  Future<Response> handle(Request request, String id) async {
    if (!writers.allows(request.headers['authorization'])) return _denied();
    if (id.isEmpty) {
      return request.method == 'GET'
          ? _overview()
          : Response(405, headers: {'allow': 'GET'});
    }
    // The pattern of an id leaves no way out of the folder.
    if (!isBlockId(id)) return blockNotFound();
    try {
      return await switch (request.method) {
        'GET' || 'HEAD' => _read(request, id),
        'PUT' => _write(request, id),
        'DELETE' => _remove(id),
        _ => Response(405, headers: {'allow': 'GET, HEAD, PUT, DELETE'}),
      };
    } on _Refused catch (refused) {
      return Response(refused.status);
    } on HttpException {
      // The sender went away in the middle of it.
      return Response(400);
    } on FileSystemException catch (error) {
      // 28: no space left on the device.
      final full = error.osError?.errorCode == 28;
      stdout.writeln('Meme sets: ${full ? 'the disk is full' : error.message}');
      return Response(full ? 507 : 500);
    }
  }

  Response _denied() {
    final time = now();
    if (time.difference(_failuresSince) >= const Duration(minutes: 1)) {
      _failuresSince = time;
      _failures = 0;
    }
    return ++_failures > _maxFailures
        ? Response(429, headers: {'retry-after': '60'})
        : Response(401, headers: {'www-authenticate': 'Bearer'});
  }

  Future<Response> _overview() async {
    final blocks = <Map<String, Object>>[];
    var used = 0;
    for (final (file, id) in await _blocks()) {
      final bytes = await file.length();
      used += bytes;
      if (!await _mark(id).exists()) blocks.add({'id': id, 'bytes': bytes});
    }
    return Response.ok(
      jsonEncode({'used': used, 'limit': maxTotalBytes, 'blocks': blocks}),
      headers: {
        'content-type': 'application/json',
        'cache-control': 'no-store, no-transform',
      },
    );
  }

  Future<List<(File, String)>> _blocks() async => [
    if (await directory.exists())
      await for (final entry in directory.list())
        if (entry is File)
          if (entry.uri.pathSegments.last case final id when isBlockId(id))
            (entry, id),
  ];

  /// Whether writers see the block [id].
  Future<bool> _exists(String id) async =>
      await _file(id).exists() && !await _mark(id).exists();

  Future<Response> _read(Request request, String id) => _alone(() async {
    if (!await _exists(id)) return blockNotFound();
    final file = _file(id);
    // Whoever asks is about to use it: no clean-up takes it away now.
    await _touch(file);
    const headers = {
      'content-type': 'application/octet-stream',
      // A proxy that compresses would change the version.
      'cache-control': 'no-store, no-transform',
    };
    if (request.method == 'HEAD') {
      return Response.ok(
        null,
        headers: {...headers, 'content-length': '${await file.length()}'},
      );
    }
    if (await file.length() <= _inMemory) {
      final bytes = await file.readAsBytes();
      return Response.ok(
        bytes,
        headers: {...headers, 'etag': _tag(sha256.convert(bytes))},
      );
    }
    final tag = await _version(id);
    return (await sendBlock(
      request,
      file,
    )).change(headers: {...headers, 'etag': ?tag});
  });

  static String _tag(Digest digest) => '"$digest"';

  Future<String?> _version(String id) async => await _exists(id)
      ? _tag(await sha256.bind(_file(id).openRead()).first)
      : null;

  Future<void> _touch(File file) async {
    try {
      await file.setLastModified(now());
    } on FileSystemException {
      // Copied there by somebody else: then it only counts as older.
    }
  }

  Future<Response> _write(Request request, String id) async {
    final replaces = request.headers['if-match'];
    final creates = request.headers['if-none-match'] == '*';
    if ((replaces != null) == creates) return Response(428);
    final pending = File(
      '${directory.path}/${_pendingNumber++}$_pendingSuffix',
    );
    var taken = 0;
    try {
      final size = request.contentLength;
      final free = maxTotalBytes - await _used();
      var refused = (size ?? 0) > maxBlockBytes
          ? 413
          : _reserved + (size ?? 0) > free
          ? 507
          : null;
      // A declared size is set aside at once, anything else as it comes.
      if (refused == null) taken = size ?? 0;
      _reserved += taken;
      await directory.create(recursive: true);
      final sink = pending.openWrite();
      var received = 0;
      try {
        // What is refused is still read (up to a point): a connection that is
        // cut instead would look like a broken line to the sender.
        await for (final piece in request.read()) {
          received += piece.length;
          if (received > 2 * maxBlockBytes) break;
          if (received > maxBlockBytes) refused ??= 413;
          if (refused != null) continue;
          if (received > taken) {
            _reserved += received - taken;
            taken = received;
          }
          sink.add(piece);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      if (refused != null) throw _Refused(refused);
      if (received == 0) throw const _Refused(400);
      return await _alone(() async {
        final there = await _exists(id);
        if (creates) {
          if (there) {
            await _touch(_file(id));
            return Response(412);
          }
        } else if (!there || await _version(id) != replaces) {
          return Response(412);
        }
        final used = await _used();
        if (used + taken > maxTotalBytes) return Response(507);
        if (replaces != null) await _keepVersion(id);
        final file = _file(id);
        final before = await file.exists() ? await file.length() : 0;
        await pending.rename(file.path);
        _counted = used + taken - before;
        if (await _mark(id).exists()) await _mark(id).delete();
        return Response(creates ? 201 : 204);
      });
    } finally {
      _reserved -= taken;
      if (await pending.exists()) await pending.delete();
    }
  }

  /// What [_used] counted last, and when.
  int? _counted;
  DateTime _countedAt = DateTime(0);

  /// Bytes of all blocks. Counting thousands of files for each one of an
  /// upload would take longer than the upload, so a count is carried on for a
  /// minute (an import may write into the folder as well).
  Future<int> _used() async {
    final known = _counted;
    if (known != null &&
        now().difference(_countedAt).abs() < const Duration(minutes: 1)) {
      return known;
    }
    var used = 0;
    for (final (file, _) in await _blocks()) {
      used += await file.length();
    }
    _countedAt = now();
    return _counted = used;
  }

  /// Copies the block [id] aside before it is replaced.
  Future<void> _keepVersion(String id) async {
    final folder = Directory('${directory.path}/versions');
    await folder.create();
    final time = now().toUtc().microsecondsSinceEpoch.toString();
    await _file(id).copy('${folder.path}/$id.${time.padLeft(17, '0')}');
    final kept = [
      await for (final entry in folder.list())
        if (entry is File && entry.uri.pathSegments.last.startsWith('$id.'))
          entry.path,
    ]..sort();
    for (final path in kept.take(
      kept.length > _keptVersions ? kept.length - _keptVersions : 0,
    )) {
      await File(path).delete();
    }
  }

  Future<Response> _remove(String id) => _alone(() async {
    if (!await _exists(id)) return blockNotFound();
    // Just written or asked for: most likely the list of the sets that names
    // it is still on its way.
    final age = now().difference(await _file(id).lastModified());
    if (age < grace) return Response(409);
    await _mark(id).create(recursive: true);
    await _touch(_mark(id));
    return Response(204);
  });

  /// Deletes the blocks that were removed longer than [grace] ago.
  Future<void> sweep() => _alone(() async {
    final marks = Directory('${directory.path}/deleted');
    if (!await marks.exists()) return;
    await for (final mark in marks.list()) {
      if (mark is! File) continue;
      if (now().difference(await mark.lastModified()) < grace) continue;
      final file = _file(mark.uri.pathSegments.last);
      if (await file.exists()) await file.delete();
      _counted = null;
      await mark.delete();
    }
  });
}
