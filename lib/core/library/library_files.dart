/// Library files on the disk (apps); browsers have bytes only.
library;

export 'library_files_web.dart' if (dart.library.io) 'library_files_io.dart';
