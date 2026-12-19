/// Saving a large file that already lies on the disk (#210): the apps write
/// big exports (meme archives) into a temporary file and hand that over, so
/// the export is never held in memory as a whole. Browsers have no files and
/// keep saving bytes through `saveFile`.
library;

export 'save_file_path_web.dart' if (dart.library.io) 'save_file_path_io.dart';
