import 'package:archive/archive_io.dart';

import '../models/models.dart';
import 'media_store.dart';
import 'meme_archive.dart';

/// Whether archives can be read from a file path here.
const bool canReadMemeArchiveFiles = true;

/// Reads the meme archive at [path] entry by entry (see
/// [decodeMemeArchiveStream]); with [staging] the pictures go from file to
/// file, only one at a time is in memory.
MemeArchive decodeMemeArchiveFile(
  String path, {
  String fallbackName = 'Memes',
  MediaStaging? staging,
}) {
  final InputFileStream input;
  try {
    input = InputFileStream(path);
  } on Object {
    throw const MemeArchiveException('Die Datei kann nicht gelesen werden.');
  }
  try {
    return decodeMemeArchiveStream(
      input,
      fallbackName: fallbackName,
      keep: staging?.keep,
    );
  } finally {
    input.closeSync();
  }
}

/// Writes the archive of [sets] to the file [path].
void encodeMemeArchiveFile(
  String path,
  MemeLibrary library,
  List<MemeSet> sets, {
  Quiz? quiz,
}) {
  final output = OutputFileStream(path);
  try {
    writeMemeArchive(library, sets, output, quiz: quiz);
  } finally {
    output.closeSync();
  }
}
