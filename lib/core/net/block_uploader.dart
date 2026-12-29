/// The host's side of the block store (#228): uploads one block after the
/// other beside the game, survives lost connections and says how far it is.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:web_socket_channel/web_socket_channel.dart';

import 'block_protocol.dart';
import 'close_socket.dart';
import 'retry_backoff.dart';

/// How far the uploads are.
typedef BlockUploadProgress = ({int waiting, int sentBytes, int totalBytes});

final class _Job {
  _Job(this.id, this.read, {required this.urgent});

  final String id;
  final Future<Uint8List> Function() read;
  bool urgent;
  final done = Completer<BlockRefusal?>();
}

/// See the library.
final class BlockUploader {
  /// [connect] opens the connection, [roomKey] tells the secret of the room
  /// at that moment (`null` while the host is not in its room).
  BlockUploader({
    required WebSocketChannel Function() connect,
    required String? Function() roomKey,
    this.onProgress,
    RetryBackoff? backoff,
  }) : _connect = connect,
       _roomKey = roomKey,
       _backoff = backoff ?? RetryBackoff();

  final WebSocketChannel Function() _connect;
  final String? Function() _roomKey;
  final RetryBackoff _backoff;

  /// Told about every change.
  final void Function(BlockUploadProgress progress)? onProgress;

  /// Bytes sent ahead of what the server confirmed.
  static const _window = 4 * blockReportBytes;

  final _jobs = <_Job>[];
  final _sources = <String, Future<Uint8List> Function()>{};
  final _stored = <String>{};
  bool _running = false;
  bool _closed = false;
  WebSocketChannel? _socket;
  StreamIterator<Map<String, dynamic>>? _answers;
  Timer? _ping;
  Timer? _retry;
  Completer<void>? _pause;

  /// Whether [close] was called.
  bool get isClosed => _closed;

  /// Whether the server holds the block [id].
  bool isStored(String id) => _stored.contains(id);

  /// Uploads the block [id], which [read] encrypts when its turn comes (and
  /// again, should the server lose it). Completes with `null` once the
  /// server has it, otherwise with the reason why not. [urgent] ones go
  /// first.
  Future<BlockRefusal?> upload(
    String id,
    Future<Uint8List> Function() read, {
    bool urgent = false,
  }) {
    if (_stored.contains(id)) return Future.value();
    if (_closed) return Future.value(BlockRefusal.unavailable);
    for (final job in _jobs) {
      if (job.id == id) {
        job.urgent |= urgent;
        return job.done.future;
      }
    }
    final job = _Job(id, read, urgent: urgent);
    _jobs.add(job);
    _report();
    unawaited(_run());
    return job.done.future;
  }

  /// The waiting block [id] goes first from now on.
  void hurry(String id) {
    for (final job in _jobs) {
      if (job.id == id) job.urgent = true;
    }
  }

  /// Takes blocks nobody needs any more off the server.
  void delete(Iterable<String> ids) {
    final gone = [
      for (final id in ids)
        if (_stored.remove(id)) id,
    ];
    ids.forEach(_sources.remove);
    if (gone.isEmpty) return;
    _deletions.addAll(gone);
    unawaited(_run());
  }

  final _deletions = <String>[];

  /// The host is back in its room: whatever the server lost meanwhile (it
  /// may have restarted) is uploaded again.
  void resume() {
    _drop();
    _checkStored = true;
    _pause?.complete();
    _pause = null;
    unawaited(_run());
  }

  bool _checkStored = false;

  /// Ends every upload.
  void close() {
    _closed = true;
    _drop();
    _retry?.cancel();
    _pause?.complete();
    _pause = null;
    for (final job in _jobs) {
      job.done.complete(BlockRefusal.unavailable);
    }
    _jobs.clear();
  }

  void _drop() {
    _ping?.cancel();
    _ping = null;
    final socket = _socket;
    _socket = null;
    // Ends a wait for an answer that will never come.
    unawaited(_answers?.cancel());
    _answers = null;
    if (socket != null) unawaited(closeSocket(socket));
  }

  void _report([int sent = 0, int total = 0]) => onProgress?.call((
    waiting: _jobs.length,
    sentBytes: sent,
    totalBytes: total,
  ));

  bool get _hasWork =>
      _jobs.isNotEmpty || _deletions.isNotEmpty || _checkStored;

  Future<void> _run() async {
    if (_running) return;
    _running = true;
    var attempt = 0;
    try {
      while (!_closed && _hasWork) {
        try {
          final socket = _socket ?? await _open();
          attempt = 0;
          if (_deletions.isNotEmpty) {
            socket.sink.add(
              jsonEncode({
                'type': 'delete',
                'ids': [..._deletions],
              }),
            );
            _deletions.clear();
          }
          if (_jobs.isEmpty) continue;
          final job = _jobs.firstWhere(
            (job) => job.urgent,
            orElse: () => _jobs.first,
          );
          final Uint8List bytes;
          try {
            bytes = await job.read();
          } on Object {
            // The host cannot read its own file: no use in trying again.
            _finish(job, BlockRefusal.unavailable);
            continue;
          }
          final refusal = await _send(socket, job.id, bytes);
          if (refusal == null) {
            _stored.add(job.id);
            _sources[job.id] = job.read;
          }
          _finish(job, refusal);
        } on Object {
          // Connection lost or not there yet.
          _drop();
          if (_closed) return;
          _pause = Completer<void>();
          _retry = Timer(_backoff.delayFor(++attempt), () {
            _pause?.complete();
            _pause = null;
          });
          await _pause!.future;
          _retry?.cancel();
        }
      }
    } finally {
      _running = false;
    }
  }

  void _finish(_Job job, BlockRefusal? refusal) {
    _jobs.remove(job);
    if (!job.done.isCompleted) job.done.complete(refusal);
    _report();
  }

  Future<Map<String, dynamic>> _next() async {
    final answers = _answers;
    if (answers == null) throw StateError('closed');
    while (true) {
      if (!await answers.moveNext().timeout(const Duration(seconds: 30))) {
        throw StateError('closed');
      }
      if (answers.current['type'] != 'pong') return answers.current;
    }
  }

  Future<WebSocketChannel> _open() async {
    final key = _roomKey();
    if (key == null) throw StateError('no room');
    final socket = _connect();
    _socket = socket;
    await socket.ready.timeout(const Duration(seconds: 10));
    _answers = StreamIterator(
      socket.stream.map(
        (dynamic frame) => jsonDecode(frame as String) as Map<String, dynamic>,
      ),
    );
    socket.sink.add(jsonEncode({'type': 'room', 'key': key}));
    final ready = await _next();
    if (ready['type'] != 'ready') throw StateError('not ready');
    final there = {...(ready['blocks'] as List<dynamic>).cast<String>()};
    _checkStored = false;
    final lost = _stored.difference(there);
    _stored.removeAll(lost);
    for (final id in lost) {
      if (_sources.remove(id) case final read?) {
        _jobs.add(_Job(id, read, urgent: true));
      }
    }
    // Proxies close connections that stay silent.
    _ping = Timer.periodic(const Duration(seconds: 25), (_) {
      _socket?.sink.add('{"type":"ping"}');
    });
    return socket;
  }

  Future<BlockRefusal?> _send(
    WebSocketChannel socket,
    String id,
    Uint8List bytes,
  ) async {
    socket.sink.add(
      jsonEncode({'type': 'block', 'id': id, 'bytes': bytes.length}),
    );
    BlockRefusal? refused(Map<String, dynamic> answer) =>
        answer['type'] == 'refused' && answer['id'] == id
        ? BlockRefusal.parse(answer['reason'])
        : null;
    final first = await _next();
    if (first case {'type': 'stored'}) return null;
    if (refused(first) case final refusal?) return refusal;
    if (first['type'] != 'go') throw StateError('unexpected');
    var sent = 0;
    var confirmed = 0;
    while (true) {
      while (sent < bytes.length && sent - confirmed < _window) {
        final end = sent + blockPieceBytes < bytes.length
            ? sent + blockPieceBytes
            : bytes.length;
        socket.sink.add(Uint8List.sublistView(bytes, sent, end));
        sent = end;
      }
      final answer = await _next();
      if (refused(answer) case final refusal?) return refusal;
      switch (answer) {
        case {'type': 'stored'}:
          return null;
        case {'type': 'got', 'bytes': final int received}:
          confirmed = received;
          _report(confirmed, bytes.length);
        default:
          throw StateError('unexpected');
      }
    }
  }
}
