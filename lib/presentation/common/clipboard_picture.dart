/// Pictures in the clipboard: Flutter itself only knows text there. Used for
/// QR codes that somebody copied as a screenshot (#228). Resolved through a
/// conditional export (Rule 4).
library;

export 'clipboard_picture_app.dart'
    if (dart.library.js_interop) 'clipboard_picture_web.dart';
