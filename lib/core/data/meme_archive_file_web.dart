import 'meme_archive.dart';

/// Whether archives can be read from a file path here: browsers have none.
const bool canReadMemeArchiveFiles = false;

/// Browsers have no file paths; their pickers hand over the bytes.
MemeArchive decodeMemeArchiveFile(
  String path, {
  String fallbackName = 'Memes',
}) => throw UnsupportedError('No local files in a browser.');
