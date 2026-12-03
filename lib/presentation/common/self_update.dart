/// Installs a newer release from GitHub (#86): the Windows setup or the
/// Android APK, verified against `SHA256SUMS.txt`. Resolved through
/// conditional exports (Rule 4); browsers only get the release page.
library;

export 'self_update_stub.dart' if (dart.library.io) 'self_update_io.dart';
