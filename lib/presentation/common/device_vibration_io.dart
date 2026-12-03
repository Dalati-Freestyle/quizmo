import 'dart:io';

import 'package:flutter/services.dart';

import '../../core/models/vibration_strength.dart';
import 'device_vibration_result.dart';

export 'device_vibration_result.dart';

const _channel = MethodChannel('quizmo/system');

VibrationSupport get vibrationSupport => Platform.isAndroid
    ? VibrationSupport.available
    : Platform.isIOS
    ? VibrationSupport.unavailableOnIos
    : VibrationSupport.unavailable;

Future<VibrationResult> vibrateDevice(VibrationStrength strength) async {
  if (strength.pattern.isEmpty) return VibrationResult.done;
  if (!Platform.isAndroid) {
    // Elsewhere only a short haptic tick is possible, if anything.
    try {
      await HapticFeedback.vibrate();
    } on Object {
      /* Nothing to feel on this device. */
    }
    return VibrationResult.unavailable;
  }
  try {
    final done = await _channel.invokeMethod<bool>('vibrate', {
      'pattern': strength.pattern,
      'amplitude': strength.amplitude,
    });
    return done == true ? VibrationResult.done : VibrationResult.unavailable;
  } on Object {
    return VibrationResult.unavailable;
  }
}
