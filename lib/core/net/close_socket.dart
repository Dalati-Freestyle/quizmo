import 'package:web_socket_channel/web_socket_channel.dart';

/// Closes [channel] and waits for it, but never for long.
///
/// The close of a socket that never opened (host away, relay unreachable) has
/// nobody listening and never completes; the same holds for a network that
/// vanished. Whoever waited for it hung forever: a TV stopped reconnecting.
Future<void> closeSocket(
  WebSocketChannel? channel, {
  Duration patience = const Duration(seconds: 2),
}) async {
  try {
    await channel?.sink.close().timeout(patience);
  } on Object {
    // The socket is gone already; nothing left to clean up.
  }
}
