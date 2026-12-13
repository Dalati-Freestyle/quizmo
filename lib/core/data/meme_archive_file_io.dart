import 'package:archive/archive_io.dart';

import 'meme_archive.dart';

/// Whether archives can be read from a file path here.
const bool canReadMemeArchiveFiles = true;

/// Reads the meme archive at [path] entry by entry (see
/// [decodeMemeArchiveStream]).
MemeArchive decodeMemeArchiveFile(
  String path, {
  String fallbackName = 'Memes',
}) {
  final InputFileStream input;
  try {
    input = InputFileStream(path);
  } on Object {
    throw const MemeArchiveException('Die Datei kann nicht gelesen werden.');
  }
  try {
    return decodeMemeArchiveStream(input, fallbackName: fallbackName);
  } finally {
    input.closeSync();
  }
}
