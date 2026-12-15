/// The slow parts of the duplicate check (#116, #159) in the background:
/// reading the look of many pictures, and comparing all of them.
library;

import 'dart:typed_data';

import '../engine/meme_duplicates.dart';
import '../models/meme.dart';
import 'background.dart';

/// Pictures per background job: small enough that the progress moves and a
/// browser (one thread) can draw in between.
const memeScanBatch = 16;

typedef _Still = ({String id, Uint8List bytes});

Map<String, MemePictureInfo> _infosOf(List<_Still> stills) => {
  for (final still in stills) still.id: ?memePictureInfo(still.bytes),
};

List<MemePair> _pairsOf(Map<String, MemePictureInfo> infos) =>
    similarMemePairs(infos);

/// The infos of [images] by id, in their order; pictures without a still or
/// that cannot be decoded are left out. [onProgress] gets the number of
/// pictures done; the scan ends early once [cancelled] says so.
Future<Map<String, MemePictureInfo>> scanMemePictures(
  List<MemeImage> images, {
  void Function(int done)? onProgress,
  bool Function()? cancelled,
}) async {
  final found = <String, MemePictureInfo>{};
  var next = 0;
  var done = 0;
  var failed = false;

  Future<void> worker() async {
    while (next < images.length && !failed && !(cancelled?.call() ?? false)) {
      final part = images.skip(next).take(memeScanBatch).toList();
      next += part.length;
      try {
        found.addAll(
          await computeInBackground(_infosOf, [
            for (final image in part)
              if (image.stillBytes case final bytes?)
                (id: image.id, bytes: bytes),
          ]),
        );
      } on Object {
        failed = true; // the other workers stop as well
        rethrow;
      }
      done += part.length;
      if (!failed) onProgress?.call(done);
    }
  }

  await Future.wait([for (var i = 0; i < backgroundWorkers; i++) worker()]);
  return {for (final image in images) image.id: ?found[image.id]};
}

/// Every similar pair of [infos] (see [similarMemePairs]).
Future<List<MemePair>> findSimilarMemePairs(
  Map<String, MemePictureInfo> infos,
) => computeInBackground(_pairsOf, infos);
