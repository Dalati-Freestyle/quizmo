/// Browsers: runs [work] on the next event-loop turn (no shared isolates).
Future<R> runInBackground<R>(R Function() work) => Future(work);
