/// Platform-aware factory of the media store (#125).
library;

export 'media_store_factory_stub.dart'
    if (dart.library.js_interop) 'media_store_factory_web.dart'
    if (dart.library.io) 'media_store_factory_io.dart';
