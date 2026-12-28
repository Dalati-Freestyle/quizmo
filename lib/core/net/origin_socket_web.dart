import 'package:web_socket_channel/web_socket_channel.dart';

/// The browser sets the `Origin` header and its cookies itself.
WebSocketChannel connectWithOrigin(
  Uri uri,
  Uri origin, {
  Map<String, String> headers = const {},
}) => WebSocketChannel.connect(uri);
