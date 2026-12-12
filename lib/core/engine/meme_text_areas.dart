/// Suggests text boxes of a meme template (#116): large, evenly white
/// rectangles (typical of panel memes) are likely text areas. Pure Dart; the
/// editor only offers the suggestions.
library;

import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../models/meme.dart';

/// Text boxes for the white areas of the picture [bytes]: connected areas of
/// near-white pixels that cover at least [minShare] of the picture and fill
/// their bounding box to at least [minFill]. At most [maxBoxes], top to
/// bottom; empty when the picture cannot be decoded.
List<MemeTextBox> suggestMemeTextBoxes(
  Uint8List bytes, {
  double minShare = 0.03,
  double minFill = 0.82,
  int maxBoxes = 6,
}) {
  final img.Image? decoded;
  try {
    decoded = img.decodeImage(bytes, frame: 0); // GIF: the first frame
  } on Object {
    return const [];
  }
  if (decoded == null || decoded.width < 2 || decoded.height < 2) {
    return const [];
  }
  const width = 96;
  final height = (decoded.height * width / decoded.width).round().clamp(8, 400);
  final small = img.copyResize(
    decoded,
    width: width,
    height: height,
    interpolation: img.Interpolation.average,
  );
  final white = List<bool>.generate(width * height, (i) {
    final pixel = small.getPixel(i % width, i ~/ width);
    return pixel.r > 232 && pixel.g > 232 && pixel.b > 232;
  });
  final seen = List<bool>.filled(width * height, false);
  final boxes = <(MemeTextBox, double)>[];
  for (var start = 0; start < white.length; start++) {
    if (!white[start] || seen[start]) continue;
    // Flood fill one area (4 neighbours).
    var count = 0;
    var left = width, top = height, right = 0, bottom = 0;
    final stack = [start];
    seen[start] = true;
    while (stack.isNotEmpty) {
      final index = stack.removeLast();
      final x = index % width;
      final y = index ~/ width;
      count++;
      if (x < left) left = x;
      if (x > right) right = x;
      if (y < top) top = y;
      if (y > bottom) bottom = y;
      for (final next in [
        if (x > 0) index - 1,
        if (x < width - 1) index + 1,
        if (y > 0) index - width,
        if (y < height - 1) index + width,
      ]) {
        if (white[next] && !seen[next]) {
          seen[next] = true;
          stack.add(next);
        }
      }
    }
    final boxWidth = right - left + 1;
    final boxHeight = bottom - top + 1;
    final share = count / (width * height);
    final fill = count / (boxWidth * boxHeight);
    if (share < minShare || fill < minFill || share > 0.9) continue;
    // A little inside the area, so the text keeps off its edges.
    const inset = 0.5;
    final box = MemeTextBox(
      left: ((left + inset) / width).clamp(0.0, 1.0),
      top: ((top + inset) / height).clamp(0.0, 1.0),
      right: ((right + 1 - inset) / width).clamp(0.0, 1.0),
      bottom: ((bottom + 1 - inset) / height).clamp(0.0, 1.0),
      style: MemeTextStyle.plainDark,
    );
    if (box.validationErrors.isEmpty) boxes.add((box, share));
  }
  boxes.sort((a, b) => b.$2.compareTo(a.$2));
  final chosen = [for (final (box, _) in boxes.take(maxBoxes)) box]
    ..sort((a, b) => a.top.compareTo(b.top));
  return chosen;
}
