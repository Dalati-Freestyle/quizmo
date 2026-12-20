import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:web/web.dart' as web;

import '../../core/data/mp4.dart';
import 'meme_video_encoder_types.dart';
import 'meme_video_frames_web.dart' show nextVideoEvent;

/// H.264 profiles to ask for, best first: High, Main, Constrained Baseline,
/// all at level 4.2 (1080 × 1080 with 60 pictures a second).
const _codecs = ['avc1.64002a', 'avc1.4d002a', 'avc1.42e02a'];

/// Used where a file does not list its frames.
const _usualFps = 30.0;

/// The encoder of the browser (WebCodecs).
class DeviceMemeVideoEncoder implements MemeVideoEncoder {
  /// Creates the encoder.
  const DeviceMemeVideoEncoder();

  /// Missing in older browsers and on pages that are not secure.
  @override
  bool get available => globalContext.has('VideoEncoder');

  @override
  Future<Uint8List> encodeVideo(Uint8List video, MemeVideoPlan plan) async {
    final (:width, :height, :crop, :source, :fps, :texts) = plan;
    final writer = await _WebWriter.open(width, height, fps);
    final url = web.URL.createObjectURL(
      web.Blob([video.toJS].toJS, web.BlobPropertyBag(type: 'video/mp4')),
    );
    final element = web.HTMLVideoElement()
      ..muted = true
      ..playsInline = true
      ..preload = 'auto';
    web.ImageBitmap? overlay;
    try {
      final loaded = nextVideoEvent(element, 'loadeddata');
      element.src = url;
      await loaded;
      final png = (await texts.toByteData(format: ui.ImageByteFormat.png))!;
      overlay = await web.window
          .createImageBitmap(
            web.Blob(
              [png.buffer.asUint8List().toJS].toJS,
              web.BlobPropertyBag(type: 'image/png'),
            ),
          )
          .toDart;
      final canvas = web.HTMLCanvasElement()
        ..width = width
        ..height = height;
      final context = canvas.getContext('2d')! as web.CanvasRenderingContext2D
        ..imageSmoothingQuality = 'high';
      final length = math.min(
        element.duration.isFinite ? (element.duration * 1000000).round() : 0,
        memeVideoMaxDuration.inMicroseconds,
      );
      final times = source.frameTimes.isNotEmpty
          ? source.frameTimes
          : [
              for (var i = 0; i < length * _usualFps / 1000000; i++)
                (i * 1000000 / _usualFps).round(),
            ];
      final usual = (1000000 / fps).round();
      final seenWidth = element.videoWidth;
      final seenHeight = element.videoHeight;
      for (final (index, time) in times.indexed) {
        if (time >= memeVideoMaxDuration.inMicroseconds) break;
        final duration = math.max(
          1,
          index + 1 < times.length ? times[index + 1] - time : usual,
        );
        // The middle of a frame is never mistaken for its neighbour.
        final seeked = nextVideoEvent(element, 'seeked');
        element.currentTime = (time + duration / 2) / 1000000;
        await seeked;
        context
          ..drawImage(
            element,
            crop.left * seenWidth,
            crop.top * seenHeight,
            crop.width * seenWidth,
            crop.height * seenHeight,
            0,
            0,
            width,
            height,
          )
          ..drawImage(overlay, 0, 0);
        await writer.encode(
          web.VideoFrame(
            canvas,
            web.VideoFrameInit(timestamp: time, duration: duration),
          ),
          duration,
        );
      }
      return await writer.finish();
    } on Object {
      await writer.cancel();
      rethrow;
    } finally {
      overlay?.close();
      element
        ..removeAttribute('src')
        ..load();
      web.URL.revokeObjectURL(url);
    }
  }

  @override
  Future<MemeVideoWriter> open({
    required int width,
    required int height,
    required double fps,
  }) => _WebWriter.open(width, height, fps);
}

/// What comes with a picture that starts a new configuration. The bindings
/// of `package:web` promise a configuration with every picture.
extension type _Metadata._(JSObject _) implements JSObject {
  external _DecoderConfig? get decoderConfig;
}

extension type _DecoderConfig._(JSObject _) implements JSObject {
  external JSObject? get description;
}

class _WebWriter implements MemeVideoWriter {
  _WebWriter._(this._width, this._height);

  static Future<_WebWriter> open(int width, int height, double fps) async {
    final rate = fps.clamp(1.0, 120.0);
    for (final codec in _codecs) {
      final config = web.VideoEncoderConfig(
        codec: codec,
        width: width,
        height: height,
        bitrate: (0.15 * width * height * rate).clamp(400000, 8000000).round(),
        framerate: rate,
        avc: web.AvcEncoderConfig(format: 'avc'),
      );
      try {
        final support = await web.VideoEncoder.isConfigSupported(config).toDart;
        if (!support.supported) continue;
      } on Object {
        continue;
      }
      final writer = _WebWriter._(width, height);
      writer._encoder = web.VideoEncoder(
        web.VideoEncoderInit(
          output: writer._take.toJS,
          error: writer._fail.toJS,
        ),
      )..configure(config);
      return writer;
    }
    throw StateError('This browser has no H.264 encoder.');
  }

  final int _width;
  final int _height;
  late final web.VideoEncoder _encoder;
  late final _canvas = web.HTMLCanvasElement()
    ..width = _width
    ..height = _height;
  late final _context =
      _canvas.getContext('2d')! as web.CanvasRenderingContext2D;
  final _pictures = <Mp4Picture>[];
  final _durations = <int, int>{};
  Uint8List? _avcConfig;
  String? _problem;
  int _count = 0;

  void _take(web.EncodedVideoChunk chunk, [_Metadata? metadata]) {
    if (metadata?.decoderConfig?.description case final description?) {
      _avcConfig = Uint8List.fromList(
        JSUint8Array(description as JSArrayBuffer).toDart,
      );
    }
    final data = JSUint8Array.withLength(chunk.byteLength);
    chunk.copyTo(data);
    _pictures.add((
      data: data.toDart,
      time: chunk.timestamp,
      duration: _durations[chunk.timestamp] ?? 0,
      key: chunk.type == 'key',
    ));
  }

  void _fail(web.DOMException error) => _problem = error.message;

  /// Hands [frame] over (and closes it), waiting while the encoder is behind.
  Future<void> encode(web.VideoFrame frame, int duration) async {
    _durations[frame.timestamp] = duration;
    try {
      if (_problem case final problem?) throw StateError(problem);
      _encoder.encode(
        frame,
        web.VideoEncoderEncodeOptions(keyFrame: _count++ % 150 == 0),
      );
    } finally {
      frame.close();
    }
    while (_encoder.encodeQueueSize > 4 && _problem == null) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
  }

  @override
  Future<void> add(ui.Image picture, Duration time, Duration duration) async {
    final pixels = (await picture.toByteData())!.buffer;
    // Through a canvas like the videos: browsers mark the colours of raw
    // pixels differently.
    _context.putImageData(
      web.ImageData(pixels.asUint8ClampedList().toJS, _width, _height.toJS),
      0,
      0,
    );
    await encode(
      web.VideoFrame(
        _canvas,
        web.VideoFrameInit(
          timestamp: time.inMicroseconds,
          duration: duration.inMicroseconds,
        ),
      ),
      duration.inMicroseconds,
    );
  }

  @override
  Future<Uint8List> finish() async {
    await _encoder.flush().toDart;
    _encoder.close();
    if (_problem case final problem?) throw StateError(problem);
    final config = _avcConfig;
    if (config == null || _pictures.isEmpty) {
      throw StateError('The browser encoded nothing.');
    }
    return writeMp4(
      pictures: _pictures,
      avcConfig: config,
      width: _width,
      height: _height,
    );
  }

  @override
  Future<void> cancel() async {
    if (_encoder.state != 'closed') _encoder.close();
  }
}
