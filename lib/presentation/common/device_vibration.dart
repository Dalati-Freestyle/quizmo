/// Vibrates the device (#84): `navigator.vibrate` in browsers, the vibrator
/// service on Android. Resolved through conditional exports (Rule 4).
library;

export 'device_vibration_stub.dart'
    if (dart.library.js_interop) 'device_vibration_web.dart'
    if (dart.library.io) 'device_vibration_io.dart';
