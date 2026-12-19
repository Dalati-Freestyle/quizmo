/// Animated memes as GIF files (#147): the frames of a GIF template (or of
/// a video, captured by the browser) with the texts burned into every frame.
/// Pure Dart (package:image), so it runs in a background isolate.
///
/// The texts come as one transparent PNG ([overlayPng]) drawn by the same
/// painter as the still export, so the animated meme looks exactly like the
/// one on screen.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../models/meme.dart';

/// Longest side of an animated export: GIF frames are big and slow to
/// encode, and memes are shared at this size anyway.
const memeGifMaxSide = 480;

/// At most this many frames are written; longer animations are sampled.
const memeGifMaxFrames = 150;

/// The size an animated export of a [width] × [height] template gets.
({int width, int height}) memeGifSize(
  int width,
  int height, {
  int maxSide = memeGifMaxSide,
}) {
  final scale = math.min(1.0, maxSide / math.max(width, height));
  return (
    width: math.max(1, (width * scale).round()),
    height: math.max(1, (height * scale).round()),
  );
}

/// [gif] (an animated GIF template) with [overlayPng] on every frame, as an
/// animated GIF of the overlay's size, showing only [crop] of it (#214).
/// `null` when [gif] cannot be decoded.
Uint8List? composeMemeGif(
  Uint8List gif,
  Uint8List overlayPng, {
  MemeCrop? crop,
}) {
  final source = img.decodeGif(gif);
  final overlay = img.decodePng(overlayPng);
  if (source == null || overlay == null) return null;
  final frames = source.frames;
  final step = (frames.length / memeGifMaxFrames).ceil().clamp(1, 1 << 20);
  final out = <(img.Image, int)>[];
  for (var i = 0; i < frames.length; i += step) {
    var duration = 0;
    for (var j = i; j < math.min(i + step, frames.length); j++) {
      duration += frames[j].frameDuration;
    }
    out.add((frames[i], duration <= 0 ? 100 * step : duration));
  }
  return _encode(out, overlay, crop);
}

/// Raw RGBA [frames] of [width] × [height] (captured from a video), each
/// shown [frameDurationMs] (or as long as [durationsMs] says), with
/// [overlayPng] on top, as an animated GIF of the overlay's size. `null`
/// without frames.
Uint8List? composeMemeGifFromFrames(
  List<Uint8List> frames, {
  required int width,
  required int height,
  required int frameDurationMs,
  required Uint8List overlayPng,
  List<int>? durationsMs,
  MemeCrop? crop,
}) {
  final overlay = img.decodePng(overlayPng);
  if (frames.isEmpty || overlay == null) return null;
  final step = (frames.length / memeGifMaxFrames).ceil().clamp(1, 1 << 20);
  return _encode(
    [
      for (var i = 0; i < frames.length; i += step)
        (
          img.Image.fromBytes(
            width: width,
            height: height,
            bytes: frames[i].buffer,
            bytesOffset: frames[i].offsetInBytes,
            numChannels: 4,
            order: img.ChannelOrder.rgba,
          ),
          durationsMs == null
              ? frameDurationMs * step
              : durationsMs.skip(i).take(step).fold(0, (sum, ms) => sum + ms),
        ),
    ],
    overlay,
    crop,
  );
}

Uint8List _encode(
  List<(img.Image, int)> frames,
  img.Image overlay,
  MemeCrop? crop,
) {
  img.Image? animation;
  for (final (full, duration) in frames) {
    final frame = crop == null
        ? full
        : img.copyCrop(
            img.Image.from(full, noAnimation: true),
            x: (crop.left * full.width).round(),
            y: (crop.top * full.height).round(),
            width: math.max(1, (crop.width * full.width).round()),
            height: math.max(1, (crop.height * full.height).round()),
          );
    final canvas = img.copyResize(
      // One frame only (a frame of a decoded GIF still knows its siblings),
      // and true colour instead of the GIF's palette for the composite.
      img.Image.from(frame, noAnimation: true).convert(numChannels: 4),
      width: overlay.width,
      height: overlay.height,
      interpolation: img.Interpolation.average,
    );
    img.compositeImage(canvas, overlay);
    canvas.frameDuration = duration;
    if (animation == null) {
      animation = canvas;
    } else {
      animation.addFrame(canvas);
    }
  }
  // Octree keeps flat colours (white text, black outlines) exact; the
  // default neural quantizer loses them on pictures with few colours.
  return img.GifEncoder(
    repeat: 0,
    quantizerType: img.QuantizerType.octree,
  ).encode(animation!);
}
