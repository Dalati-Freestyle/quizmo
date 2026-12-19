/// Keeps a hosting device serving in the background (#211): on Android a
/// foreground service with a notification, wake and Wi-Fi locks; elsewhere
/// nothing is needed (desktop systems do not freeze a running app, browsers
/// never host in the LAN).
library;

export 'hosting_keepalive_stub.dart'
    if (dart.library.io) 'hosting_keepalive_io.dart';
