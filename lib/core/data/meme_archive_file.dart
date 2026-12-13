/// Reading a meme archive straight from a file where the platform has files
/// (apps): the import runs in the background isolate and reads entry by
/// entry from the disk, so a large archive is never held in memory as a whole
/// and never copied between isolates (#125). Browsers hand over the bytes.
library;

export 'meme_archive_file_web.dart'
    if (dart.library.io) 'meme_archive_file_io.dart';
