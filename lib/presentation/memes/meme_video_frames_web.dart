import 'dart:async';
import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'meme_video_frames_types.dart';

/// Whether this device can read the frames of a video.
bool get canReadVideoFrames => true;

/// Plays [video] in a hidden video element and draws it into a canvas frame
/// by frame (seeking, so it does not depend on playback speed). `null` when
/// the browser cannot decode it.
Future<MemeVideoFrames?> captureMemeVideoFrames(
  Uint8List video, {
  required String mimeType,
  required int maxSide,
}) async {
  final blob = web.Blob([video.toJS].toJS, web.BlobPropertyBag(type: mimeType));
  final url = web.URL.createObjectURL(blob);
  final element = web.HTMLVideoElement()
    ..muted = true
    ..playsInline = true
    ..preload = 'auto'
    ..src = url;
  try {
    await nextVideoEvent(element, 'loadeddata');
    final sourceWidth = element.videoWidth;
    final sourceHeight = element.videoHeight;
    if (sourceWidth == 0 || sourceHeight == 0) return null;
    final scale = math.min(1.0, maxSide / math.max(sourceWidth, sourceHeight));
    final width = math.max(1, (sourceWidth * scale).round());
    final height = math.max(1, (sourceHeight * scale).round());
    final canvas = web.HTMLCanvasElement()
      ..width = width
      ..height = height;
    final context = canvas.getContext('2d')! as web.CanvasRenderingContext2D;
    final duration = element.duration.isFinite ? element.duration : 0.0;
    final length = math.min(duration, memeVideoMaxSeconds.toDouble());
    final count = math.max(1, (length * memeVideoFps).floor());
    final frames = <Uint8List>[];
    for (var i = 0; i < count; i++) {
      final seeked = nextVideoEvent(element, 'seeked');
      element.currentTime = i / memeVideoFps;
      await seeked;
      context.drawImage(element, 0, 0, width, height);
      final data = context.getImageData(0, 0, width, height).data.toDart;
      frames.add(Uint8List.fromList(data.buffer.asUint8List()));
    }
    return (
      frames: frames,
      width: width,
      height: height,
      frameDurationMs: 1000 ~/ memeVideoFps,
    );
  } on Object {
    return null;
  } finally {
    element
      ..removeAttribute('src')
      ..load();
    web.URL.revokeObjectURL(url);
  }
}

/// Completes with the next [event] of [element], or fails on an error or
/// after a while.
Future<void> nextVideoEvent(web.HTMLVideoElement element, String event) {
  final done = Completer<void>();
  late final JSFunction onEvent;
  late final JSFunction onError;
  void cleanUp() {
    element
      ..removeEventListener(event, onEvent)
      ..removeEventListener('error', onError);
  }

  onEvent = ((web.Event _) {
    cleanUp();
    if (!done.isCompleted) done.complete();
  }).toJS;
  onError = ((web.Event _) {
    cleanUp();
    if (!done.isCompleted) done.completeError(StateError('video error'));
  }).toJS;
  element
    ..addEventListener(event, onEvent)
    ..addEventListener('error', onError);
  return done.future.timeout(
    const Duration(seconds: 10),
    onTimeout: () {
      cleanUp();
      throw TimeoutException('The video did not answer.');
    },
  );
}
