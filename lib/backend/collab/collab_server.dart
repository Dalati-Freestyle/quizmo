/// Platform-aware transport of a shared editing session (#93): the app
/// serves it in the LAN, the browser opens a room on its internet relay.
library;

export 'collab_server_stub.dart'
    if (dart.library.js_interop) 'collab_server_web.dart'
    if (dart.library.io) 'collab_server_io.dart';
