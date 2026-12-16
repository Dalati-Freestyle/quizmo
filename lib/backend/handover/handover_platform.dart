/// Sending needs a server, so only the apps offer it; both sides have their
/// own place for the incoming file (#176, Rule 4).
library;

export 'handover_platform_web.dart'
    if (dart.library.io) 'handover_platform_io.dart';
