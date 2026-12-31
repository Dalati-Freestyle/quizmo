/// Gives a TV the key of an encrypted room (#228). A TV can neither paste nor
/// photograph, so it shows a [ScreenCode] with a one-time key of its own; a
/// device in the room reads it and sends the room key back, sealed with that
/// key. The relay in between only carries the sealed bytes.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

import '../crypto/session_code.dart';
import '../crypto/streaming_aead.dart';
import 'relay_access.dart';
import 'sealed_waiter.dart';

const _cipher = StreamingAead();

List<int> _context(ScreenCode code) => utf8.encode(
  'quizmo/screen/1|${code.server.origin}|${code.room}|${code.screen}',
);

/// The key of the room, sealed for the TV that shows [code].
Future<Uint8List> sealForScreen(ScreenCode code, Uint8List roomKey) =>
    _cipher.seal(roomKey, key: code.key, context: _context(code));

/// Opens what [sealForScreen] made; throws a [DamagedDataException] for
/// anything else.
Future<Uint8List> openForScreen(ScreenCode code, Uint8List sealed) async {
  final key = await _cipher.open(
    sealed,
    key: code.key,
    context: _context(code),
  );
  if (key.length != 32) throw const DamagedDataException();
  return key;
}

Uri _addressOf(ScreenCode code) =>
    code.server.replace(path: '/rooms/${code.room}/screen/${code.screen}');

/// How sending the key to a TV ended.
enum ScreenSendResult {
  /// The TV has the key.
  sent,

  /// No TV waits under this code any more.
  gone,

  /// The server cannot be reached.
  failed,
}

/// Sends [roomKey] to the TV that shows [code].
Future<ScreenSendResult> sendKeyToScreen(
  ScreenCode code,
  Uint8List roomKey, {
  http.Client? client,
}) async {
  final uri = _addressOf(code);
  final http.Client used = client ?? http.Client();
  try {
    final response = await used
        .post(
          uri,
          headers: RelaySignIns.headersFor(uri),
          body: base64Encode(await sealForScreen(code, roomKey)),
        )
        .timeout(const Duration(seconds: 10));
    return switch (response.statusCode) {
      200 => ScreenSendResult.sent,
      404 || 410 => ScreenSendResult.gone,
      _ => ScreenSendResult.failed,
    };
  } on Object {
    return ScreenSendResult.failed;
  } finally {
    if (client == null) used.close();
  }
}

/// The TV's side: waits at the relay until somebody sent the key for [code].
final class ScreenWaiter {
  /// Starts waiting; [onKey] runs once with the key of the room.
  ScreenWaiter(
    this.code, {
    required void Function(Uint8List key) onKey,
    WebSocketChannel Function(Uri)? connect,
    Duration retryDelay = const Duration(seconds: 4),
  }) : _waiter = SealedWaiter(
         _addressOf(code),
         open: (sealed) => openForScreen(code, sealed),
         onOpened: onKey,
         connect: connect,
         retryDelay: retryDelay,
       );

  /// The code the TV shows.
  final ScreenCode code;

  final SealedWaiter<Uint8List> _waiter;

  /// Stops waiting.
  void close() => _waiter.close();
}
