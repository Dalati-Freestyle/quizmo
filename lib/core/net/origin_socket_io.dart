import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// Installed apps announce the server's origin like its own web page.
WebSocketChannel connectWithOrigin(Uri uri, Uri origin) =>
    IOWebSocketChannel.connect(uri, headers: {'Origin': origin.origin});
