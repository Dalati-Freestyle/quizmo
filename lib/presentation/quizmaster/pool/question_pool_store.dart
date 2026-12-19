/// Platform-aware factory for the persistent question pool.
library;

export 'question_pool_store_stub.dart'
    if (dart.library.js_interop) 'question_pool_store_web.dart'
    if (dart.library.io) 'question_pool_store_io.dart';
