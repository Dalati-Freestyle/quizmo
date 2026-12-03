import '../../core/models/vibration_strength.dart';
import 'device_vibration_result.dart';

export 'device_vibration_result.dart';

VibrationSupport get vibrationSupport => VibrationSupport.unavailable;

Future<VibrationResult> vibrateDevice(VibrationStrength strength) async =>
    VibrationResult.unavailable;
