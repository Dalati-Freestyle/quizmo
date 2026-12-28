import 'dart:typed_data';

/// Frames of a video: RGBA pictures of [width] × [height], each shown
/// [frameDurationMs].
typedef MemeVideoFrames = ({
  List<Uint8List> frames,
  int width,
  int height,
  int frameDurationMs,
});

/// Frames per second of an animated export of a video.
const memeVideoFps = 10;

/// At most this long a video is exported (memes are short loops).
const memeVideoMaxSeconds = 8;
