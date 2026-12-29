import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'background_inline.dart';

/// Runs [work] in a background isolate and returns its result. [work] must
/// only capture sendable values (no open files, sockets or platform
/// channels); errors are rethrown here.
Future<R> runInBackground<R>(FutureOr<R> Function() work) =>
    runBackgroundWorkInline ? Future.sync(work) : Isolate.run(work);

/// How many background jobs are worth running at the same time: one core
/// stays free for the UI, phones keep to two (memory).
int get backgroundWorkers {
  if (runBackgroundWorkInline) return 1;
  final most = Platform.isAndroid || Platform.isIOS ? 2 : 4;
  return (Platform.numberOfProcessors - 1).clamp(1, most);
}
