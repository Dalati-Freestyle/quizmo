import 'dart:io';
import 'dart:typed_data';

import '../data/media_store_io.dart';
import '../models/media_attachment.dart';
import 'library_document.dart';
import 'library_media.dart';

final class _FileBytes implements LibraryBytes {
  _FileBytes(this._path) : length = File(_path).lengthSync();

  final String _path;

  @override
  final int length;

  @override
  Future<Uint8List> read(int start, int end) async {
    final file = await File(_path).open();
    try {
      await file.setPosition(start);
      final bytes = await file.read(end - start);
      if (bytes.length != end - start) throw LibraryDocumentException.damaged;
      return bytes;
    } finally {
      await file.close();
    }
  }
}

/// The library file at [path].
LibraryBytes openLibraryFile(String path) {
  try {
    return _FileBytes(path);
  } on FileSystemException {
    throw const LibraryDocumentException(
      'Die Datei kann nicht gelesen werden.',
    );
  }
}

/// Writes a library file: the head with the document, then the media one
/// after the other, never more than a piece of one in memory. Top level for
/// the background.
void writeLibraryFile(
  ({String path, Uint8List start, List<MediaAsset> media}) job,
) {
  final out = File(job.path).openSync(mode: FileMode.write);
  try {
    out.writeFromSync(job.start);
    for (final asset in job.media) {
      final file = fileOfSource(asset.source);
      if (file == null) {
        out.writeFromSync(
          asset.bytes ??
              (throw const LibraryDocumentException(
                'Ein Bild, Ton oder Video fehlt auf diesem Gerät.',
              )),
        );
        continue;
      }
      final input = file.openSync();
      try {
        while (true) {
          final piece = input.readSync(1024 * 1024);
          if (piece.isEmpty) break;
          out.writeFromSync(piece);
        }
      } finally {
        input.closeSync();
      }
    }
  } finally {
    out.closeSync();
  }
}

/// A medium of [document] for the one receiver of a sync, read from its file
/// where it has one; `null` for any other id.
({int bytes, Stream<List<int>> Function(int start, int end) read})?
libraryMediumOf(LibraryDocument document, String id) {
  final asset = document.assets[id];
  if (asset == null) return null;
  if (fileOfSource(asset.source) case final file?) {
    return (bytes: file.lengthSync(), read: file.openRead);
  }
  final bytes = asset.bytes;
  if (bytes == null) return null;
  return (
    bytes: bytes.length,
    read: (start, end) =>
        Stream.value(Uint8List.sublistView(bytes, start, end)),
  );
}
