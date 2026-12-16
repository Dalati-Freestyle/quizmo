/// Hands a finished meme to the share sheet of the device (#206). Resolved
/// through a conditional export (Rule 4).
library;

export 'meme_share_app.dart' if (dart.library.js_interop) 'meme_share_web.dart';
export 'meme_share_outcome.dart';
