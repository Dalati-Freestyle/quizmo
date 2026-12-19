import '../models/models.dart';
import 'media_store.dart';
import 'meme_archive.dart';

/// Whether archives can be read from a file path here: browsers have none.
const bool canReadMemeArchiveFiles = false;

/// Browsers have no file paths; their pickers hand over the bytes.
MemeArchive decodeMemeArchiveFile(
  String path, {
  String fallbackName = 'Memes',
  MediaStaging? staging,
}) => throw UnsupportedError('No local files in a browser.');

/// Browsers have no files to write to.
void encodeMemeArchiveFile(
  String path,
  MemeLibrary library,
  List<MemeSet> sets, {
  Quiz? quiz,
}) => throw UnsupportedError('No local files in a browser.');
