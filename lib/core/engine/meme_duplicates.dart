/// Finding pictures that look alike (#116 duplicate check): a difference
/// hash per picture, groups of pictures within a chosen distance, and the
/// picture of a group that is best kept. Pure Dart (package:image).
library;

import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../models/meme.dart';

/// Size and look of a picture: a 64 bit difference hash as 8 bytes (works on
/// the web, where integers have 53 bits).
final class MemePictureInfo {
  /// Creates the info.
  const MemePictureInfo({
    required this.hash,
    required this.width,
    required this.height,
    this.animated = false,
  });

  /// Difference hash (dHash, 9 × 8 grey values compared row by row).
  final Uint8List hash;

  final int width;
  final int height;

  /// Whether the picture is an animated GIF (more than one frame).
  final bool animated;

  /// Number of pixels.
  int get pixels => width * height;
}

/// The info of the picture [bytes], `null` when it cannot be decoded.
MemePictureInfo? memePictureInfo(Uint8List bytes) {
  final img.Image? decoded;
  try {
    decoded = img.decodeImage(bytes, frame: 0); // GIF: the first frame
  } on Object {
    return null;
  }
  if (decoded == null) return null;
  var animated = false;
  try {
    animated = (img.GifDecoder().startDecode(bytes)?.numFrames ?? 1) > 1;
  } on Object {
    animated = false;
  }
  final small = img.grayscale(
    img.copyResize(
      decoded,
      width: 9,
      height: 8,
      interpolation: img.Interpolation.average,
    ),
  );
  final hash = Uint8List(8);
  for (var y = 0; y < 8; y++) {
    var byte = 0;
    for (var x = 0; x < 8; x++) {
      final left = small.getPixel(x, y).luminance;
      final right = small.getPixel(x + 1, y).luminance;
      byte = (byte << 1) | (left > right ? 1 : 0);
    }
    hash[y] = byte;
  }
  return MemePictureInfo(
    hash: hash,
    width: decoded.width,
    height: decoded.height,
    animated: animated,
  );
}

/// Number of differing bits of two hashes (0–64).
int hashDistance(Uint8List a, Uint8List b) {
  var distance = 0;
  for (var i = 0; i < 8; i++) {
    var bits = a[i] ^ b[i];
    while (bits != 0) {
      distance += bits & 1;
      bits >>= 1;
    }
  }
  return distance;
}

/// Groups of pictures (ids) whose hashes differ in at most [maxDistance]
/// bits, each with at least two pictures; a group may hold more than two
/// (a picture imported three times). Groups and members keep the order of
/// [infos].
List<List<String>> similarMemeGroups(
  Map<String, MemePictureInfo> infos, {
  required int maxDistance,
}) {
  final ids = infos.keys.toList();
  final parent = {for (final id in ids) id: id};
  String root(String id) {
    var current = id;
    while (parent[current] != current) {
      parent[current] = parent[parent[current]]!;
      current = parent[current]!;
    }
    return current;
  }

  for (var i = 0; i < ids.length; i++) {
    for (var j = i + 1; j < ids.length; j++) {
      if (hashDistance(infos[ids[i]]!.hash, infos[ids[j]]!.hash) <=
          maxDistance) {
        final a = root(ids[i]);
        final b = root(ids[j]);
        if (a != b) parent[b] = a;
      }
    }
  }
  final groups = <String, List<String>>{};
  for (final id in ids) {
    groups.putIfAbsent(root(id), () => []).add(id);
  }
  return [
    for (final group in groups.values)
      if (group.length > 1) group,
  ];
}

/// The picture of [group] recommended to keep: a video template or an
/// animated GIF first (a still of it loses the motion; a video's info comes
/// from its poster), then the most pixels, then the larger
/// file, then a lossless format (PNG before WebP before GIF and JPEG).
String recommendedMemeToKeep(
  List<MemeImage> group,
  Map<String, MemePictureInfo> infos,
) {
  int format(MemeImage image) => switch (image.asset.mimeType) {
    'image/png' => 2,
    'image/webp' => 1,
    _ => 0,
  };
  final sorted = [...group]
    ..sort((a, b) {
      int moving(MemeImage image) =>
          image.isVideo || (infos[image.id]?.animated ?? false) ? 1 : 0;
      final animated = moving(b).compareTo(moving(a));
      if (animated != 0) return animated;
      final pixels = (infos[b.id]?.pixels ?? 0).compareTo(
        infos[a.id]?.pixels ?? 0,
      );
      if (pixels != 0) return pixels;
      final size = (b.asset.data?.length ?? 0).compareTo(
        a.asset.data?.length ?? 0,
      );
      if (size != 0) return size;
      return format(b).compareTo(format(a));
    });
  return sorted.first.id;
}
