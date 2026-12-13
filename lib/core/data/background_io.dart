import 'dart:isolate';

import 'background_inline.dart';

/// Runs [work] in a background isolate and returns its result. [work] must
/// only capture sendable values (no open files, sockets or platform
/// channels); errors are rethrown here.
Future<R> runInBackground<R>(R Function() work) =>
    runBackgroundWorkInline ? Future.sync(work) : Isolate.run(work);
