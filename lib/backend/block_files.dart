/// Sends encrypted blocks (#228) from disk, piece by piece: a block is never
/// in the memory of the server as a whole.
library;

import 'dart:async';
import 'dart:io';

import 'package:shelf/shelf.dart';

/// The one answer for every block that is not there: unknown, deleted, of
/// another room or not even an id. It must never tell them apart.
Response blockNotFound() => Response.notFound('Not found');

final _range = RegExp(r'^bytes=(\d+)-(\d*)$');
const _pieceBytes = 64 * 1024;

/// Answers a GET or HEAD for the block in [file], one byte range included.
/// [onDone] runs exactly once when nothing is read any more.
Future<Response> sendBlock(
  Request request,
  File file, {
  void Function()? onDone,
}) async {
  RandomAccessFile? open;
  var streaming = false;
  var finished = false;
  void done() {
    if (finished) return;
    finished = true;
    onDone?.call();
  }

  try {
    open = await file.open();
    final length = await open.length();
    final headers = {
      // Nothing that says what it is.
      'content-type': 'application/octet-stream',
      // The device keeps what it may keep itself, decrypted and checked.
      'cache-control': 'no-store',
      'accept-ranges': 'bytes',
    };
    if (request.method == 'HEAD') {
      return Response.ok(
        null,
        headers: {...headers, 'content-length': '$length'},
      );
    }
    var start = 0;
    var end = length - 1;
    final match = _range.firstMatch(request.headers['range']?.trim() ?? '');
    if (match != null) {
      start = int.tryParse(match[1]!) ?? length;
      final last = match[2]!.isEmpty ? end : int.tryParse(match[2]!) ?? end;
      if (start >= length || last < start) {
        return Response(416, headers: {'content-range': 'bytes */$length'});
      }
      if (last < end) end = last;
    }
    streaming = true;
    return Response(
      match == null ? 200 : 206,
      body: _read(open, start, end - start + 1, done),
      headers: {
        ...headers,
        'content-length': '${end - start + 1}',
        if (match != null) 'content-range': 'bytes $start-$end/$length',
      },
    );
  } on FileSystemException {
    return blockNotFound();
  } finally {
    if (!streaming) {
      if (open != null) await _close(open);
      done();
    }
  }
}

Stream<List<int>> _read(
  RandomAccessFile file,
  int start,
  int count,
  void Function() done,
) async* {
  try {
    await file.setPosition(start);
    var left = count;
    while (left > 0) {
      final piece = await file.read(left < _pieceBytes ? left : _pieceBytes);
      if (piece.isEmpty) break;
      left -= piece.length;
      // Let go before the last piece leaves: the client may be faster than
      // the end of this stream.
      if (left <= 0) {
        await _close(file);
        done();
      }
      yield piece;
    }
  } finally {
    await _close(file);
    done();
  }
}

Future<void> _close(RandomAccessFile file) async {
  try {
    await file.close();
  } on FileSystemException {
    // Already closed.
  }
}
