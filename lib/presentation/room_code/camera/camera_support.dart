/// Whether this device can scan a code live (#228): phones and tablets, in the
/// Android app and in browsers. Apart from the camera itself, which is loaded
/// only when somebody scans. Resolved through a conditional export (Rule 4).
library;

export 'camera_support_app.dart'
    if (dart.library.js_interop) 'camera_support_web.dart';
