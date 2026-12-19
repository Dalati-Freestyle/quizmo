import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../core/data/background.dart';
import 'meme_video_frames_types.dart';

const _channel = MethodChannel('quizmo/system');

/// Where the Windows function lives instead of the app itself (tests).
@visibleForTesting
String? videoFramesLibrary;

/// Whether this device can read the frames of a video.
bool get canReadVideoFrames => Platform.isAndroid || Platform.isWindows;

/// The frames of [video], no side longer than [maxSide]; `null` when this
/// device cannot read it. Native code writes them into a temporary file, so
/// they never go through a method channel.
Future<MemeVideoFrames?> captureMemeVideoFrames(
  Uint8List video, {
  required String mimeType,
  required int maxSide,
}) async {
  if (!canReadVideoFrames) return null;
  final folder = await Directory.systemTemp.createTemp('quizmo-frames-');
  try {
    final source = p.join(folder.path, 'video.mp4');
    final target = p.join(folder.path, 'frames.rgba');
    await File(source).writeAsBytes(video);
    final (int, int, int)? size;
    if (Platform.isWindows) {
      size = await computeInBackground(_captureOnWindows, (
        library: videoFramesLibrary,
        source: source,
        target: target,
        maxSide: maxSide,
      ));
    } else {
      final found = await _channel.invokeMapMethod<String, int>('videoFrames', {
        'source': source,
        'target': target,
        'maxSide': maxSide,
        'fps': memeVideoFps,
        'maxMs': memeVideoMaxSeconds * 1000,
      });
      size = found == null
          ? null
          : (found['width']!, found['height']!, found['count']!);
    }
    if (size == null) return null;
    final (width, height, count) = size;
    final pixels = await File(target).readAsBytes();
    final length = width * height * 4;
    if (pixels.length < length * count) return null;
    return (
      frames: [
        for (var i = 0; i < count; i++)
          Uint8List.sublistView(pixels, i * length, (i + 1) * length),
      ],
      width: width,
      height: height,
      frameDurationMs: 1000 ~/ memeVideoFps,
    );
  } finally {
    try {
      await folder.delete(recursive: true);
    } on FileSystemException {
      // A leftover in the temporary folder is cleaned up by the system.
    }
  }
}

typedef _NativeFrames = Int32 Function(
  Pointer<Utf16> source,
  Pointer<Utf16> target,
  Int32 maxSide,
  Int32 fps,
  Int32 maxMs,
  Pointer<Int32> width,
  Pointer<Int32> height,
);
typedef _Frames = int Function(
  Pointer<Utf16> source,
  Pointer<Utf16> target,
  int maxSide,
  int fps,
  int maxMs,
  Pointer<Int32> width,
  Pointer<Int32> height,
);

/// `QuizmoVideoFrames` of windows/runner/video_frames.cpp.
(int, int, int)? _captureOnWindows(
  ({String? library, String source, String target, int maxSide}) job,
) {
  final library = job.library == null
      ? DynamicLibrary.executable()
      : DynamicLibrary.open(job.library!);
  final capture = library.lookupFunction<_NativeFrames, _Frames>(
    'QuizmoVideoFrames',
  );
  final source = job.source.toNativeUtf16();
  final target = job.target.toNativeUtf16();
  final size = calloc<Int32>(2);
  try {
    final count = capture(
      source,
      target,
      job.maxSide,
      memeVideoFps,
      memeVideoMaxSeconds * 1000,
      size,
      size + 1,
    );
    return count <= 0 ? null : (size[0], size[1], count);
  } finally {
    malloc
      ..free(source)
      ..free(target);
    calloc.free(size);
  }
}
