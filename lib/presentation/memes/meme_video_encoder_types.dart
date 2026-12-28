import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../../core/data/mp4.dart';
import '../../core/models/meme.dart';

/// Longest side of a meme saved as a video: what messengers keep.
const memeVideoMaxSide = 1080;

/// Shortest side of such a video where the longest allows it: the encoder of
/// Windows refuses pictures below 48 pixels.
const memeVideoMinSide = 64;

/// At most this long a video is exported (memes are short loops).
const memeVideoMaxDuration = Duration(seconds: 60);

/// The size the video of a [width] × [height] picture gets: the same, with
/// even sides (H.264 stores colours for two by two pixels).
({int width, int height}) memeVideoSize(int width, int height) {
  final short = math.min(width, height);
  final most = memeVideoMaxSide / math.max(width, height);
  final scale = math.min(most, math.max(1.0, memeVideoMinSide / short));
  int even(int side) => math.max(2, (side * scale / 2).round() * 2);
  return (width: even(width), height: even(height));
}

/// What to make of a video template: the [crop] of the [source], scaled to
/// [width] × [height], with [texts] (a transparent picture of that size) on
/// every frame. [fps] is the usual rate; the frames keep their own times.
typedef MemeVideoPlan = ({
  Mp4Video source,
  MemeCrop crop,
  int width,
  int height,
  double fps,
  ui.Image texts,
});

/// Makes H.264 videos with what the device brings along.
abstract interface class MemeVideoEncoder {
  /// Whether this device can make videos at all. One of them may still fail.
  bool get available;

  /// [video] (MP4) as [plan] says, without sound; the frames pass one by one.
  /// Throws when the device cannot read or write it.
  Future<Uint8List> encodeVideo(Uint8List video, MemeVideoPlan plan);

  /// Starts a video of finished pictures.
  Future<MemeVideoWriter> open({
    required int width,
    required int height,
    required double fps,
  });
}

/// A video under way; it must be finished or cancelled.
abstract interface class MemeVideoWriter {
  /// Adds an opaque [picture] of the size of the video, shown from [time] for
  /// [duration].
  Future<void> add(ui.Image picture, Duration time, Duration duration);

  /// The finished MP4.
  Future<Uint8List> finish();

  /// Gives the video up.
  Future<void> cancel();
}
