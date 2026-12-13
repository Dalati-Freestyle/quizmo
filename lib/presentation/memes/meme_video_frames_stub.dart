import 'dart:typed_data';

/// Frames of a video: RGBA pictures of [width] × [height], each shown
/// [frameDurationMs].
typedef MemeVideoFrames = ({
  List<Uint8List> frames,
  int width,
  int height,
  int frameDurationMs,
});

/// Without a browser no frames can be read from a video.
Future<MemeVideoFrames?> captureMemeVideoFrames(
  Uint8List video, {
  required String mimeType,
  required int maxSide,
}) async => null;
