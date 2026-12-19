/// Moving the media of a library (#222, #224) without ever holding many of
/// them in memory: they are read in batches, checked against their id and put
/// aside next to the media store, all in the background.
library;

import 'dart:typed_data';

import '../data/media_store.dart';
import '../models/media_attachment.dart';
import 'library_document.dart';

/// The bytes of a library file, read in parts.
abstract interface class LibraryBytes {
  int get length;
  Future<Uint8List> read(int start, int end);
}

/// A library file in memory (browsers).
final class MemoryLibraryBytes implements LibraryBytes {
  const MemoryLibraryBytes(this.bytes);
  final Uint8List bytes;

  @override
  int get length => bytes.length;

  @override
  Future<Uint8List> read(int start, int end) async =>
      Uint8List.sublistView(bytes, start, end);
}

/// Gets the bytes of one medium after the other, in the given order.
typedef LibraryMediaReader = Future<List<Uint8List>> Function(
  List<LibraryMedium> batch,
);

/// An opened library file: its document and the way to its media.
Future<({LibraryDocument document, LibraryMediaReader read})> openLibrary(
  LibraryBytes file,
) async {
  if (file.length < LibraryContainer.headBytes) {
    throw LibraryDocumentException.damaged;
  }
  final head = await file.read(0, LibraryContainer.headBytes);
  final size = LibraryContainer.documentBytes(head);
  final end = LibraryContainer.headBytes + size;
  if (end > file.length) throw LibraryDocumentException.damaged;
  final document = LibraryContainer.open(
    head,
    await file.read(LibraryContainer.headBytes, end),
    file.length,
  );
  final offsets = LibraryContainer.offsets(document, size);
  return (
    document: document,
    read: (batch) async => [
      for (final LibraryMedium(:id, :bytes) in batch)
        await file.read(offsets[id]!, offsets[id]! + bytes),
    ],
  );
}

/// The bytes of [batch] in its order, up to [parallel] fetched at a time:
/// thousands of small pictures would otherwise wait for each other.
Future<List<Uint8List>> fetchLibraryMedia(
  List<LibraryMedium> batch,
  Future<Uint8List> Function(String id, int bytes) fetch, {
  int parallel = 6,
}) async {
  final result = List<Uint8List?>.filled(batch.length, null);
  var next = 0;
  var failed = false;
  Future<void> worker() async {
    while (next < batch.length && !failed) {
      final index = next++;
      try {
        result[index] = await fetch(batch[index].id, batch[index].bytes);
      } on Object {
        failed = true;
        rethrow;
      }
    }
  }

  await Future.wait([for (var i = 0; i < parallel; i++) worker()]);
  return [for (final bytes in result) bytes!];
}

/// [media] in groups of at most [maxBytes] (a larger one stands alone), so a
/// phone holds little at a time and a thousand thumbnails share one job.
Iterable<List<LibraryMedium>> libraryBatches(
  Iterable<LibraryMedium> media, {
  int maxBytes = 16 * 1024 * 1024,
  int maxItems = 64,
}) sync* {
  var batch = <LibraryMedium>[];
  var bytes = 0;
  for (final medium in media) {
    if (batch.isNotEmpty &&
        (bytes + medium.bytes > maxBytes || batch.length >= maxItems)) {
      yield batch;
      batch = [];
      bytes = 0;
    }
    batch.add(medium);
    bytes += medium.bytes;
  }
  if (batch.isNotEmpty) yield batch;
}

/// Checks every medium against its id and type and puts it aside ([staging],
/// the apps) or keeps it in memory. Top level for the background.
List<MediaAsset> keepLibraryMedia(
  ({List<LibraryMedium> media, List<Uint8List> bytes, MediaStaging? staging})
  job,
) {
  final kept = <MediaAsset>[];
  for (final (index, medium) in job.media.indexed) {
    final asset = MediaAsset.raw(
      id: medium.id,
      mimeType: medium.mimeType,
      bytes: job.bytes[index],
    );
    try {
      asset.validate();
    } on Object {
      throw LibraryDocumentException.damaged;
    }
    kept.add(job.staging?.keep(asset) ?? asset);
  }
  return kept;
}
