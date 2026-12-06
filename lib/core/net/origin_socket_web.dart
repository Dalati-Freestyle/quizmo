import 'package:web_socket_channel/web_socket_channel.dart';

/// The browser sets the `Origin` header itself.
WebSocketChannel connectWithOrigin(Uri uri, Uri origin) =>
    WebSocketChannel.connect(uri);
