/// Heavy work (decoding and encoding the libraries, hashing pictures) away
/// from the UI isolate, so loading indicators keep turning and the app stays
/// responsive with libraries of several hundred megabytes.
///
/// On `dart:io` platforms the work runs in a short-lived isolate of the same
/// group: strings (the Base64 media inside the documents) are shared, not
/// copied, and the result comes back without a copy. Browsers have no such
/// isolates; there the work runs on the next event-loop turn.
library;

export 'background_inline.dart';
export 'background_web.dart' if (dart.library.io) 'background_io.dart';
