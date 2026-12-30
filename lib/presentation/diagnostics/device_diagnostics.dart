/// Feeds the technical log of this device (#227) with what only the app knows:
/// uncaught errors, version, platform, and going to the background.
library;

import 'dart:async';

import 'package:flutter/foundation.dart' hide DiagnosticLevel;
import 'package:flutter/widgets.dart' hide DiagnosticLevel;

import '../../core/diagnostics/diagnostic_log.dart';
import '../common/bundled_web_client.dart' show hostAppVersion;
import 'device_errors_stub.dart'
    if (dart.library.js_interop) 'device_errors_web.dart';

bool _started = false;

/// Starts the log of this device; call it once, before `runApp`.
void initializeDeviceDiagnostics() {
  if (_started) return;
  _started = true;
  final log = DiagnosticLog.device;
  log.platform = devicePlatform();
  log.add(DiagnosticKind.app, 'App started');
  recordUncaughtErrors(log);
  listenForPageErrors(log);
  // Kept for the whole run of the app.
  AppLifecycleListener(
    onStateChange: (state) =>
        log.add(DiagnosticKind.app, 'App is ${state.name}'),
  );
  unawaited(
    hostAppVersion().then<void>(
      (version) => log.app = version ?? '',
      onError: (Object _) {},
    ),
  );
}

/// Writes uncaught errors into [log] and leaves them to whoever handled them
/// before.
void recordUncaughtErrors(DiagnosticLog log) {
  final showError = FlutterError.onError;
  FlutterError.onError = (details) {
    log.addError(details.exception, details.stack);
    showError?.call(details);
  };
  final dispatcher = PlatformDispatcher.instance;
  final onError = dispatcher.onError;
  dispatcher.onError = (error, stack) {
    log.addError(error, stack);
    return onError?.call(error, stack) ?? false;
  };
}

/// Writes that a medium or sound did not play; [what] names its kind, never
/// the file.
void logMediaProblem(String what, [Object? error]) {
  final log = DiagnosticLog.device;
  error == null
      ? log.add(
          DiagnosticKind.media,
          '$what failed',
          level: DiagnosticLevel.warning,
        )
      : log.addError(
          error,
          null,
          kind: DiagnosticKind.media,
          prefix: '$what failed',
          level: DiagnosticLevel.warning,
        );
}
