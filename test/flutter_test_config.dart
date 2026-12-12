import 'dart:async';

import 'package:quizmo/core/data/background.dart';

/// Applies to every test below `test/`.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  // Widget tests run in fake time, where a background isolate never reports
  // back: library work runs inline (see `background.dart`).
  runBackgroundWorkInline = true;
  await testMain();
}
