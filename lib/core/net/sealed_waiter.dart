/// Waits at the relay for one sealed message (#228): a TV for the key of its
/// room, a new device for the key of the fixed meme sets.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:web_socket_channel/web_socket_channel.dart';

import 'close_socket.dart';

/// Connects to an address until somebody sent what [open] can open.
final class SealedWaiter<T> {
  /// Starts waiting at [address]; [onOpened] runs once.
  SealedWaiter(
    this.address, {
    required this.open,
    required this.onOpened,
    this.onWaiting,
    WebSocketChannel Function(Uri)? connect,
    this.retryDelay = const Duration(seconds: 4),
  }) : _connect = connect ?? WebSocketChannel.connect {
    unawaited(_wait());
  }

  /// Where the relay hands the message out (`https`).
  final Uri address;

  /// Opens the message; throws an [Exception] for anything else.
  final Future<T> Function(Uint8List sealed) open;

  /// See the constructor.
  final void Function(T content) onOpened;

  /// Whether the relay knows of the waiting device, after every change.
  final void Function(bool waiting)? onWaiting;

  /// Pause before the next attempt when the connection ends.
  final Duration retryDelay;

  final WebSocketChannel Function(Uri) _connect;
  WebSocketChannel? _channel;
  bool _closed = false;

  Future<void> _wait() async {
    while (!_closed) {
      try {
        final channel = _connect(
          address.replace(scheme: address.scheme == 'https' ? 'wss' : 'ws'),
        );
        _channel = channel;
        await channel.ready.timeout(const Duration(seconds: 10));
        if (!_closed) onWaiting?.call(true);
        await for (final frame in channel.stream) {
          if (_closed) return;
          if (frame is! String || frame.length > 1024) continue;
          try {
            final content = await open(base64Decode(frame));
            if (_closed) return;
            close();
            onOpened(content);
            return;
          } on Exception {
            // Not from somebody who read the code: keep waiting.
          }
        }
      } on Object {
        // The relay is away or restarts.
      }
      unawaited(closeSocket(_channel));
      if (_closed) return;
      onWaiting?.call(false);
      await Future<void>.delayed(retryDelay);
    }
  }

  /// Stops waiting.
  void close() {
    if (_closed) return;
    _closed = true;
    unawaited(closeSocket(_channel));
  }
}
