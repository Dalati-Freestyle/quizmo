import 'dart:async';

/// Browsers: runs [work] on the next event-loop turn (no shared isolates).
Future<R> runInBackground<R>(FutureOr<R> Function() work) => Future(work);

/// Browsers share one thread: jobs at the same time gain nothing.
int get backgroundWorkers => 1;
