import 'dart:ffi';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../core/data/background.dart';
import '../../core/data/mp4.dart';
import 'meme_video_encoder_types.dart';
import 'meme_video_frames_io.dart' show videoFramesLibrary;

const _channel = MethodChannel('quizmo/system');

/// The encoders of Windows (windows/runner/meme_video.cpp, through FFI) and
/// Android (MemeVideo.kt). Both write into a temporary file.
class DeviceMemeVideoEncoder implements MemeVideoEncoder {
  /// Creates the encoder.
  const DeviceMemeVideoEncoder();

  @override
  bool get available => Platform.isWindows || Platform.isAndroid;

  @override
  Future<Uint8List> encodeVideo(Uint8List video, MemeVideoPlan plan) async {
    final overlay = await _rgba(plan.texts);
    final folder = await _folder();
    try {
      final source = p.join(folder.path, 'source.mp4');
      final target = p.join(folder.path, 'meme.mp4');
      await File(source).writeAsBytes(video);
      if (Platform.isWindows) {
        final count = await computeInBackground(_writeOnWindows, (
          library: videoFramesLibrary,
          source: source,
          target: target,
          overlay: overlay,
          width: plan.width,
          height: plan.height,
          left: plan.crop.left,
          top: plan.crop.top,
          right: plan.crop.right,
          bottom: plan.crop.bottom,
          rotation: plan.source.rotation,
          fps: plan.fps,
        ));
        if (count <= 0) throw StateError('Media Foundation: $count');
      } else {
        await _channel.invokeMethod<int>('memeVideo', {
          'source': source,
          'target': target,
          'overlay': overlay,
          'width': plan.width,
          'height': plan.height,
          'left': plan.crop.left,
          'top': plan.crop.top,
          'right': plan.crop.right,
          'bottom': plan.crop.bottom,
          'fps': plan.fps,
          'maxMs': memeVideoMaxDuration.inMilliseconds,
        });
      }
      return mp4FastStart(await File(target).readAsBytes());
    } finally {
      await _remove(folder);
    }
  }

  @override
  Future<MemeVideoWriter> open({
    required int width,
    required int height,
    required double fps,
  }) async {
    final folder = await _folder();
    final target = p.join(folder.path, 'meme.mp4');
    try {
      if (Platform.isWindows) {
        return _WindowsWriter(folder, target, width, height, fps);
      }
      await _channel.invokeMethod<bool>('memeVideoOpen', {
        'target': target,
        'width': width,
        'height': height,
        'fps': fps,
      });
      return _AndroidWriter(folder, target);
    } on Object {
      await _remove(folder);
      rethrow;
    }
  }
}

Future<Directory> _folder() =>
    Directory.systemTemp.createTemp('quizmo-meme-video-');

Future<void> _remove(Directory folder) async {
  try {
    await folder.delete(recursive: true);
  } on FileSystemException {
    // A leftover in the temporary folder is cleaned up by the system.
  }
}

Future<Uint8List> _rgba(ui.Image picture) async =>
    (await picture.toByteData())!.buffer.asUint8List();

class _AndroidWriter implements MemeVideoWriter {
  _AndroidWriter(this._folder, this._target);

  final Directory _folder;
  final String _target;

  @override
  Future<void> add(ui.Image picture, Duration time, Duration duration) async =>
      _channel.invokeMethod<bool>('memeVideoAdd', {
        'rgba': await _rgba(picture),
        'time': time.inMicroseconds,
        'duration': duration.inMicroseconds,
      });

  @override
  Future<Uint8List> finish() async {
    try {
      await _channel.invokeMethod<bool>('memeVideoClose', {'keep': true});
      return mp4FastStart(await File(_target).readAsBytes());
    } finally {
      await _remove(_folder);
    }
  }

  @override
  Future<void> cancel() async {
    try {
      await _channel.invokeMethod<bool>('memeVideoClose', {'keep': false});
    } finally {
      await _remove(_folder);
    }
  }
}

/// The functions of windows/runner/meme_video.cpp, in the app itself or (in
/// tests) in [videoFramesLibrary].
DynamicLibrary _windows(String? library) => library == null
    ? DynamicLibrary.executable()
    : DynamicLibrary.open(library);

class _WindowsWriter implements MemeVideoWriter {
  _WindowsWriter(this._folder, this._target, int width, int height, double fps)
    : _length = width * height * 4 {
    final library = _windows(videoFramesLibrary);
    final open = library
        .lookupFunction<
          Pointer<Void> Function(Pointer<Utf16>, Int32, Int32, Double),
          Pointer<Void> Function(Pointer<Utf16>, int, int, double)
        >('QuizmoVideoOpen');
    _add = library
        .lookupFunction<
          Int32 Function(Pointer<Void>, Pointer<Uint8>, Int64, Int64),
          int Function(Pointer<Void>, Pointer<Uint8>, int, int)
        >('QuizmoVideoAdd');
    _close = library
        .lookupFunction<
          Int32 Function(Pointer<Void>, Int32),
          int Function(Pointer<Void>, int)
        >('QuizmoVideoClose');
    final path = _target.toNativeUtf16();
    try {
      _video = open(path, width, height, fps);
    } finally {
      malloc.free(path);
    }
    if (_video == nullptr) throw StateError('Media Foundation: no encoder');
    _pixels = malloc<Uint8>(_length);
  }

  final Directory _folder;
  final String _target;
  final int _length;
  late final int Function(Pointer<Void>, Pointer<Uint8>, int, int) _add;
  late final int Function(Pointer<Void>, int) _close;
  late final Pointer<Void> _video;
  late final Pointer<Uint8> _pixels;

  @override
  Future<void> add(ui.Image picture, Duration time, Duration duration) async {
    _pixels.asTypedList(_length).setAll(0, await _rgba(picture));
    if (_add(_video, _pixels, time.inMicroseconds, duration.inMicroseconds) !=
        1) {
      throw StateError('Media Foundation: frame refused');
    }
  }

  @override
  Future<Uint8List> finish() async {
    try {
      malloc.free(_pixels);
      if (_close(_video, 1) != 1) {
        throw StateError('Media Foundation: file not completed');
      }
      return mp4FastStart(await File(_target).readAsBytes());
    } finally {
      await _remove(_folder);
    }
  }

  @override
  Future<void> cancel() async {
    malloc.free(_pixels);
    _close(_video, 0);
    await _remove(_folder);
  }
}

/// `QuizmoMemeVideo`, in a background isolate.
int _writeOnWindows(
  ({
    String? library,
    String source,
    String target,
    Uint8List overlay,
    int width,
    int height,
    double left,
    double top,
    double right,
    double bottom,
    int rotation,
    double fps,
  })
  job,
) {
  final write = _windows(job.library)
      .lookupFunction<
        Int32 Function(
          Pointer<Utf16>,
          Pointer<Utf16>,
          Pointer<Uint8>,
          Int32,
          Int32,
          Double,
          Double,
          Double,
          Double,
          Int32,
          Double,
          Int32,
        ),
        int Function(
          Pointer<Utf16>,
          Pointer<Utf16>,
          Pointer<Uint8>,
          int,
          int,
          double,
          double,
          double,
          double,
          int,
          double,
          int,
        )
      >('QuizmoMemeVideo');
  final source = job.source.toNativeUtf16();
  final target = job.target.toNativeUtf16();
  final overlay = malloc<Uint8>(job.overlay.length);
  try {
    overlay.asTypedList(job.overlay.length).setAll(0, job.overlay);
    return write(
      source,
      target,
      overlay,
      job.width,
      job.height,
      job.left,
      job.top,
      job.right,
      job.bottom,
      job.rotation,
      job.fps,
      memeVideoMaxDuration.inMilliseconds,
    );
  } finally {
    malloc
      ..free(source)
      ..free(target)
      ..free(overlay);
  }
}
