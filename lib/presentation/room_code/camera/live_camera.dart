/// The camera for scanning a code (#228). Resolved through a conditional
/// export (Rule 4); import it deferred, through `scan_code_page.dart`.
library;

export 'live_camera_app.dart'
    if (dart.library.js_interop) 'live_camera_web.dart';
export 'live_camera_types.dart';
