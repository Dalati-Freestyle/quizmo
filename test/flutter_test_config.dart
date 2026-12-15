import 'dart:async';

import 'package:quizmo/core/data/background.dart';
import 'package:quizmo/presentation/common/media_store_access.dart';

/// Applies to every test below `test/`.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  // Widget tests run in fake time, where a background isolate never reports
  // back: library work runs inline (see `background.dart`).
  runBackgroundWorkInline = true;
  // No clean-up of the device's media store half a minute after a test.
  mediaSweepEnabled = false;
  await testMain();
}
