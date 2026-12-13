/// Platform-aware factory of the meme library storage (#116).
library;

export 'meme_library_store_stub.dart'
    if (dart.library.html) 'meme_library_store_web.dart'
    if (dart.library.io) 'meme_library_store_io.dart';
