import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import '../../core/models/vibration_strength.dart';
import 'device_vibration_result.dart';

export 'device_vibration_result.dart';

bool get _isIos {
  final agent = web.window.navigator.userAgent;
  return RegExp(r'iPhone|iPad|iPod').hasMatch(agent) ||
      (agent.contains('Macintosh') && web.window.navigator.maxTouchPoints > 1);
}

VibrationSupport get vibrationSupport {
  if (_isIos) return VibrationSupport.unavailableOnIos;
  final navigator = web.window.navigator as JSObject;
  return navigator.has('vibrate')
      ? VibrationSupport.available
      : VibrationSupport.unavailable;
}

Future<VibrationResult> vibrateDevice(VibrationStrength strength) async {
  if (strength.pattern.isEmpty) return VibrationResult.done;
  if (vibrationSupport != VibrationSupport.available) {
    return VibrationResult.unavailable;
  }
  try {
    // Chrome answers `false` without a tap on the page or while it is hidden.
    final accepted = web.window.navigator.vibrate(
      [for (final ms in strength.pattern) ms.toJS].toJS,
    );
    return accepted ? VibrationResult.done : VibrationResult.blocked;
  } on Object {
    return VibrationResult.unavailable;
  }
}
