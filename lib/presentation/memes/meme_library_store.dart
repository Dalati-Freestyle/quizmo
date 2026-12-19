/// Platform-aware factory of the meme library storage (#116).
library;

export 'meme_library_store_stub.dart'
    if (dart.library.js_interop) 'meme_library_store_web.dart'
    if (dart.library.io) 'meme_library_store_io.dart';
