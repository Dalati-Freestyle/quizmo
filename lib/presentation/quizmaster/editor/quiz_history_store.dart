/// Platform-aware factory for the version history and trash (#108).
library;

export 'quiz_history_store_stub.dart'
    if (dart.library.js_interop) 'quiz_history_store_web.dart'
    if (dart.library.io) 'quiz_history_store_io.dart';
