/// Host side of the step by step picture reveal (#100): turns the picture
/// into hidden stages. Guests only ever receive these stages until the
/// reveal is over, never the original (`visibleGuestMedia`).
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;

import '../models/models.dart';

/// Longest edge of a stage; stages only have to be recognisable.
const int pictureStageEdge = 720;

/// The [PictureReveal.steps] hidden stages of [picture] (JPEG, most hidden
/// first), or an empty list when the picture cannot be decoded.
List<MediaAsset> pictureStages(
  MediaAsset picture,
  PictureReveal reveal, {
  String seed = '',
}) {
  final bytes = picture.bytes;
  if (bytes == null) return const [];
  img.Image? decoded;
  try {
    decoded = img.decodeImage(bytes);
  } on Object {
    decoded = null;
  }
  if (decoded == null) return const [];
  var source = decoded;
  final longest = source.width > source.height ? source.width : source.height;
  if (longest > pictureStageEdge) {
    source = source.width >= source.height
        ? img.copyResize(source, width: pictureStageEdge)
        : img.copyResize(source, height: pictureStageEdge);
  }
  return [
    for (var stage = 0; stage < reveal.steps; stage++)
      _asset(
        img.encodeJpg(
          _stage(source, reveal.mode, stage, reveal.steps, seed),
          quality: 80,
        ),
      ),
  ];
}

MediaAsset _asset(Uint8List bytes) => MediaAsset(
  id: sha256.convert(bytes).toString(),
  mimeType: 'image/jpeg',
  data: base64Encode(bytes),
);

/// Stage [stage] of [steps] (0 = most hidden); the original is stage [steps].
img.Image _stage(
  img.Image source,
  PictureRevealMode mode,
  int stage,
  int steps,
  String seed,
) {
  final w = source.width;
  final h = source.height;
  // 0 at the start, approaching 1 towards the original.
  final progress = stage / steps;
  switch (mode) {
    case PictureRevealMode.pixelate:
      // From 6 blocks across to blocks of a few pixels.
      final columns = (6 * math.pow(math.max(w / 12, 1), progress))
          .round()
          .clamp(2, w);
      final small = img.copyResize(
        source,
        width: columns,
        height: (columns * h / w).round().clamp(1, h),
        interpolation: img.Interpolation.average,
      );
      return img.copyResize(
        small,
        width: w,
        height: h,
        interpolation: img.Interpolation.nearest,
      );
    case PictureRevealMode.blur:
      final radius = (w / 12 * (1 - progress)).round().clamp(1, 80);
      return img.gaussianBlur(img.Image.from(source), radius: radius);
    case PictureRevealMode.tiles:
      const grid = 6;
      final order = displayOrder([
        for (var i = 0; i < grid * grid; i++) i,
      ], 'tiles|$seed');
      final shown = order.take((grid * grid * progress).round()).toSet();
      final result = img.Image.from(source);
      final cover = img.ColorRgb8(90, 90, 90);
      for (var i = 0; i < grid * grid; i++) {
        if (shown.contains(i)) continue;
        final x1 = (i % grid) * w ~/ grid;
        final y1 = (i ~/ grid) * h ~/ grid;
        final x2 = (i % grid + 1) * w ~/ grid - 1;
        final y2 = (i ~/ grid + 1) * h ~/ grid - 1;
        img.fillRect(result, x1: x1, y1: y1, x2: x2, y2: y2, color: cover);
      }
      return result;
    case PictureRevealMode.zoom:
      // A section of 12 % of the picture in the middle grows to all of it.
      final share = 0.12 + (1 - 0.12) * progress;
      final cw = (w * share).round().clamp(1, w);
      final ch = (h * share).round().clamp(1, h);
      final crop = img.copyCrop(
        source,
        x: (w - cw) ~/ 2,
        y: (h - ch) ~/ 2,
        width: cw,
        height: ch,
      );
      return img.copyResize(crop, width: w, height: h);
  }
}
