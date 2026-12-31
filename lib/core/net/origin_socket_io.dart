import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// Installed apps announce the server's origin like its own web page.
/// [headers] carry a sign-in for a proxy in front of it (#229).
WebSocketChannel connectWithOrigin(
  Uri uri,
  Uri origin, {
  Map<String, String> headers = const {},
}) => IOWebSocketChannel.connect(
  uri,
  headers: {...headers, 'Origin': origin.origin},
);
