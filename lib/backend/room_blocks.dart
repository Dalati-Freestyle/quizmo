/// The encrypted blocks of the open rooms (#228): written by the host of a
/// room over a connection of its own, read by its guests one by one, and gone
/// with the room. The server cannot read them, and nothing here says what
/// they are.
///
/// Files are numbered; which block is in which file is only in memory. After
/// a restart nothing is left of the rooms: their hosts upload again.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../core/crypto/media_vault.dart' show isBlockId;
import '../core/net/block_protocol.dart';
import 'block_files.dart';

/// What one server keeps at most.
final class BlockLimits {
  /// Creates the limits.
  const BlockLimits({
    this.blockBytes = 64 * _mib,
    this.roomBytes = 512 * _mib,
    this.roomBlocks = 4000,
    this.serverBytes = 4096 * _mib,
    this.downloadsPerRoom = 32,
    this.waitingPerRoom = 1024,
  });

  static const _mib = 1024 * 1024;

  /// Largest single block.
  final int blockBytes;

  /// Everything of one room.
  final int roomBytes;

  /// Number of blocks of one room.
  final int roomBlocks;

  /// Everything of all rooms.
  final int serverBytes;

  /// Downloads of one room at a time; more of them wait.
  final int downloadsPerRoom;

  /// Downloads that may wait; more are sent away for a moment.
  final int waitingPerRoom;

  /// Reads `QUIZMO_ROOM_MEDIA_MB`, the space for all rooms in MiB: unset or
  /// empty is the default, 0 switches the store off. Anything else stops the
  /// start.
  static BlockLimits? fromSetting(String? value) {
    if (value == null || value.trim().isEmpty) return const BlockLimits();
    final mib = int.tryParse(value.trim());
    if (mib == null || mib < 0 || mib > 1024 * 1024) {
      throw ArgumentError(
        'QUIZMO_ROOM_MEDIA_MB must be a whole number of MiB from 0 (off) to '
        '1048576 (default 4096).',
      );
    }
    return mib == 0 ? null : BlockLimits(serverBytes: mib * _mib);
  }
}

final class _RoomFolder {
  _RoomFolder(this.directory);

  final Directory directory;

  /// Block id to file and size.
  final blocks = <String, ({File file, int bytes})>{};
  int bytes = 0;
  int nextFile = 0;
  int downloads = 0;
  final waiting = Queue<Completer<bool>>();
  _Upload? upload;
}

/// See the library.
final class RoomBlocks {
  /// Keeps the rooms below [directory], which belongs to it alone.
  RoomBlocks(this.directory, {this.limits = const BlockLimits()});

  /// One folder per room.
  final Directory directory;

  /// See [BlockLimits].
  final BlockLimits limits;

  final _rooms = <String, _RoomFolder>{};

  /// Folders that could not be deleted yet (a file still being read on
  /// Windows).
  final _doomed = <Directory>{};
  int _bytes = 0;
  int _nextRoom = 0;

  /// Bytes of all rooms, uploads under way included.
  int get bytes => _bytes;

  /// Empties the store: whatever a crash left behind has no key any more.
  Future<void> open() async {
    if (await directory.exists()) await directory.delete(recursive: true);
    await directory.create(recursive: true);
  }

  /// Deletes everything of [room].
  Future<void> closeRoom(String room) async {
    final folder = _rooms.remove(room);
    if (folder == null) return;
    folder.upload?.close();
    _bytes -= folder.bytes;
    for (final waiting in folder.waiting) {
      waiting.complete(false);
    }
    folder.waiting.clear();
    await _delete(folder.directory);
  }

  /// Tries again what could not be deleted.
  Future<void> sweep() async {
    for (final folder in _doomed.toList()) {
      await _delete(folder);
    }
  }

  /// Deletes every room.
  Future<void> close() async {
    for (final room in _rooms.keys.toList()) {
      await closeRoom(room);
    }
    await sweep();
  }

  Future<void> _delete(Directory folder) async {
    try {
      if (await folder.exists()) await folder.delete(recursive: true);
      _doomed.remove(folder);
    } on FileSystemException {
      _doomed.add(folder);
    }
  }

  /// Answers a download of [block] in [room].
  Future<Response> download(Request request, String room, String block) async {
    final folder = _rooms[room];
    if (folder == null || !folder.blocks.containsKey(block)) {
      return blockNotFound();
    }
    if (folder.downloads >= limits.downloadsPerRoom) {
      if (folder.waiting.length >= limits.waitingPerRoom) {
        return Response(429, headers: {'retry-after': '2'});
      }
      final turn = Completer<bool>();
      folder.waiting.add(turn);
      if (!await turn.future) return blockNotFound();
    } else {
      folder.downloads++;
    }
    var held = true;
    Timer? limit;
    void release() {
      if (!held) return;
      held = false;
      limit?.cancel();
      // The place goes straight to the next one.
      if (folder.waiting.isEmpty) {
        folder.downloads--;
      } else {
        folder.waiting.removeFirst().complete(true);
      }
    }

    // A device that stops reading must not keep its place.
    limit = Timer(const Duration(minutes: 2), release);
    final file = folder.blocks[block]?.file;
    if (file == null) {
      release();
      return blockNotFound();
    }
    return sendBlock(request, file, onDone: release);
  }

  /// Serves the upload connection of the host. [roomOf] finds the open room
  /// that belongs to the secret of a host, or `null`.
  void connected(
    WebSocketChannel channel,
    String? Function(String key) roomOf,
  ) {
    _Upload(this, channel, roomOf);
  }
}

/// One upload connection.
final class _Upload {
  _Upload(this._store, this._channel, this._roomOf) {
    _helloLimit = Timer(const Duration(seconds: 15), close);
    late final StreamSubscription<dynamic> subscription;
    subscription = _channel.stream.listen(
      (dynamic frame) {
        // One frame after the other, and none is read while one is written:
        // the network slows the host down, not the memory of the server.
        subscription.pause(_take(frame));
      },
      onDone: () => unawaited(_ended()),
      onError: (Object _) => unawaited(_ended()),
      cancelOnError: true,
    );
  }

  final RoomBlocks _store;
  final WebSocketChannel _channel;
  final String? Function(String key) _roomOf;
  late final Timer _helloLimit;
  _RoomFolder? _folder;
  String? _room;
  bool _closed = false;

  // The block being written.
  String? _block;
  int _expected = 0;
  int _written = 0;
  int _reported = 0;
  File? _file;
  RandomAccessFile? _out;

  bool get _current =>
      !_closed && _folder != null && identical(_store._rooms[_room], _folder);

  void _send(Map<String, Object?> message) {
    if (!_closed) _channel.sink.add(jsonEncode(message));
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _helloLimit.cancel();
    unawaited(_channel.sink.close(3000));
    if (!_busy) unawaited(_abort());
  }

  Future<void> _ended() async {
    _closed = true;
    _helloLimit.cancel();
    if (identical(_folder?.upload, this)) _folder!.upload = null;
    await _abort();
  }

  /// Whether a frame is being worked on; the file is closed after it then.
  bool _busy = false;

  Future<void> _take(dynamic frame) async {
    _busy = true;
    try {
      await _onFrame(frame);
    } on Object {
      close();
    } finally {
      _busy = false;
    }
    if (_closed) await _abort();
  }

  /// Forgets a block that was not finished.
  Future<void> _abort() async {
    final (out, file, expected) = (_out, _file, _expected);
    _out = null;
    _file = null;
    _block = null;
    _expected = 0;
    if (out == null) return;
    // A closed room has given its space back already.
    if (identical(_store._rooms[_room], _folder)) {
      _folder!.bytes -= expected;
      _store._bytes -= expected;
    }
    try {
      await out.close();
      await file!.delete();
    } on FileSystemException {
      // The folder of the room is deleted with it.
    }
  }

  Future<void> _onFrame(dynamic frame) async {
    if (_closed) return;
    if (frame is List<int>) {
      await _onPiece(frame);
      return;
    }
    if (frame is! String || frame.length > 256 * 1024) return close();
    final json = jsonDecode(frame);
    if (_folder == null) {
      final room = switch (json) {
        {'type': 'room', 'key': final String key} when key.length <= 128 =>
          _roomOf(key),
        _ => null,
      };
      if (room == null) return close();
      await _enter(room);
      return;
    }
    if (!_current) return close();
    switch (json) {
      case {'type': 'ping'}:
        _send({'type': 'pong'});
      case {'type': 'block', 'id': final String id, 'bytes': final int bytes}
          when _out == null && isBlockId(id) && bytes > 0:
        await _begin(id, bytes);
      case {'type': 'delete', 'ids': final List<dynamic> ids} when _out == null:
        for (final id in ids) {
          final block = _folder!.blocks.remove(id);
          if (block == null) continue;
          _folder!.bytes -= block.bytes;
          _store._bytes -= block.bytes;
          try {
            await block.file.delete();
          } on FileSystemException {
            // Still being read; it goes with the folder.
          }
        }
      default:
        close();
    }
  }

  Future<void> _enter(String room) async {
    var folder = _store._rooms[room];
    if (folder == null) {
      folder = _RoomFolder(
        Directory('${_store.directory.path}/${_store._nextRoom++}'),
      );
      _store._rooms[room] = folder;
      await folder.directory.create(recursive: true);
    }
    // The host came back; its old connection may still look alive.
    folder.upload?.close();
    folder.upload = this;
    _room = room;
    _folder = folder;
    _helloLimit.cancel();
    if (!_current) return close();
    _send({
      'type': 'ready',
      'blockBytes': _store.limits.blockBytes,
      // What is still here after a lost connection.
      'blocks': [...folder.blocks.keys],
    });
  }

  Future<void> _begin(String id, int bytes) async {
    final folder = _folder!;
    final limits = _store.limits;
    if (folder.blocks.containsKey(id)) {
      _send({'type': 'stored', 'id': id});
      return;
    }
    final refusal = bytes > limits.blockBytes
        ? BlockRefusal.tooLarge
        : folder.bytes + bytes > limits.roomBytes ||
              folder.blocks.length >= limits.roomBlocks
        ? BlockRefusal.roomFull
        : _store._bytes + bytes > limits.serverBytes
        ? BlockRefusal.serverFull
        : null;
    if (refusal != null) {
      _send({'type': 'refused', 'id': id, 'reason': refusal.name});
      return;
    }
    folder.bytes += bytes;
    _store._bytes += bytes;
    _block = id;
    _expected = bytes;
    _written = 0;
    _reported = 0;
    final file = File('${folder.directory.path}/${folder.nextFile++}');
    try {
      _file = file;
      _out = await file.open(mode: FileMode.write);
    } on FileSystemException {
      if (_current) {
        folder.bytes -= bytes;
        _store._bytes -= bytes;
      }
      _block = null;
      _send({
        'type': 'refused',
        'id': id,
        'reason': BlockRefusal.serverFull.name,
      });
      return;
    }
    _send({'type': 'go', 'id': id});
  }

  Future<void> _onPiece(List<int> piece) async {
    final out = _out;
    final id = _block;
    // Pieces under way when a block was refused in the middle.
    if (out == null || id == null) return;
    if (piece.length > blockPieceBytes || _written + piece.length > _expected) {
      return close();
    }
    try {
      await out.writeFrom(piece);
    } on FileSystemException {
      // The disk is full.
      await _abort();
      _send({
        'type': 'refused',
        'id': id,
        'reason': BlockRefusal.serverFull.name,
      });
      return;
    }
    if (_closed || !_current) return _abort();
    _written += piece.length;
    if (_written < _expected) {
      if (_written - _reported >= blockReportBytes) {
        _reported = _written;
        _send({'type': 'got', 'id': id, 'bytes': _written});
      }
      return;
    }
    final (file, bytes) = (_file!, _expected);
    _out = null;
    _file = null;
    _block = null;
    _expected = 0;
    await out.close();
    if (!_current) return;
    _folder!.blocks[id] = (file: file, bytes: bytes);
    _send({'type': 'stored', 'id': id});
  }
}
