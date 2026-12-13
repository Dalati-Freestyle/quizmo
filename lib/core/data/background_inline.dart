/// Whether `runInBackground` runs its work inline instead of in an isolate.
/// Widget tests run in fake time, where an isolate never reports back; the
/// test configuration (`test/flutter_test_config.dart`) switches this on.
bool runBackgroundWorkInline = false;
