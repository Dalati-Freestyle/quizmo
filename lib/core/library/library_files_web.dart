import 'dart:typed_data';

import '../models/media_attachment.dart';
import 'library_document.dart';
import 'library_media.dart';

/// Browsers have no files.
LibraryBytes openLibraryFile(String path) =>
    throw UnsupportedError('No local files in a browser.');

/// Browsers have no files to write to.
void writeLibraryFile(
  ({String path, Uint8List start, List<MediaAsset> media}) job,
) => throw UnsupportedError('No local files in a browser.');

/// A medium of [document] for the one receiver of a sync; browsers send none.
({int bytes, Stream<List<int>> Function(int start, int end) read})?
libraryMediumOf(LibraryDocument document, String id) => null;
