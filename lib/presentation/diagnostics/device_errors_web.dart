import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import '../../core/diagnostics/diagnostic_log.dart';

/// The browser and system as the browser names them.
String devicePlatform() => 'web: ${web.window.navigator.userAgent}';

/// Errors that reach the page past Flutter, e.g. of a player or an uncaught
/// future.
void listenForPageErrors(DiagnosticLog log) {
  void add(String message, String? stack) {
    // Flutter usually reports the same error too, a moment earlier or later.
    unawaited(
      Future<void>.delayed(const Duration(milliseconds: 100), () {
        if (log.wroteAppErrorWithin(const Duration(milliseconds: 500))) {
          return;
        }
        log.addError(
          _PageError(message),
          null,
          stackText: stack,
          fromPage: true,
        );
      }),
    );
  }

  web.window.addEventListener(
    'error',
    ((web.Event event) {
      // A picture that does not load is an `Event` without a message.
      if (!event.isA<web.ErrorEvent>()) return;
      final error = event as web.ErrorEvent;
      add(error.message, _stackOf(error.error));
    }).toJS,
  );
  web.window.addEventListener(
    'unhandledrejection',
    ((web.Event event) {
      if (!event.isA<web.PromiseRejectionEvent>()) return;
      final reason = (event as web.PromiseRejectionEvent).reason;
      add('Unhandled rejection', _stackOf(reason));
    }).toJS,
  );
}

extension type _WithStack(JSObject _) implements JSObject {
  external JSAny? get stack;
}

String? _stackOf(JSAny? error) {
  if (error == null || !error.isA<JSObject>()) return null;
  final stack = _WithStack(error as JSObject).stack;
  return stack != null && stack.isA<JSString>()
      ? (stack as JSString).toDart
      : null;
}

final class _PageError {
  const _PageError(this.message);
  final String message;
  @override
  String toString() => message;
}
