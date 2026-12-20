import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:quizmo/presentation/memes/meme_video_encoder.dart';

/// One picture handed to the [FakeMemeVideoEncoder]: RGBA, when and how long.
typedef FakeVideoFrame = ({Uint8List rgba, Duration time, Duration duration});

/// Keeps what it is asked to encode; its "videos" are a few bytes of text.
class FakeMemeVideoEncoder implements MemeVideoEncoder {
  /// Creates the encoder; one that [fails] breaks with every video.
  FakeMemeVideoEncoder({this.available = true, this.fails = false});

  @override
  final bool available;
  final bool fails;

  /// The plans for video templates, and the text layer of the last one.
  final plans = <MemeVideoPlan>[];
  Uint8List? texts;

  /// The videos made of single pictures.
  final writers = <FakeMemeVideoWriter>[];

  @override
  Future<Uint8List> encodeVideo(Uint8List video, MemeVideoPlan plan) async {
    plans.add(plan);
    texts = (await plan.texts.toByteData())!.buffer.asUint8List();
    if (fails) throw StateError('no encoder');
    return utf8.encode('mp4');
  }

  @override
  Future<MemeVideoWriter> open({
    required int width,
    required int height,
    required double fps,
  }) async {
    final writer = FakeMemeVideoWriter(width, height, fps, fails: fails);
    writers.add(writer);
    return writer;
  }
}

/// A video of single pictures.
class FakeMemeVideoWriter implements MemeVideoWriter {
  /// Creates the writer.
  FakeMemeVideoWriter(this.width, this.height, this.fps, {this.fails = false});

  final int width;
  final int height;
  final double fps;
  final bool fails;
  final frames = <FakeVideoFrame>[];
  bool finished = false;
  bool cancelled = false;

  @override
  Future<void> add(ui.Image picture, Duration time, Duration duration) async {
    if (fails) throw StateError('no encoder');
    if (picture.width != width || picture.height != height) {
      throw ArgumentError('${picture.width} x ${picture.height}');
    }
    frames.add((
      rgba: (await picture.toByteData())!.buffer.asUint8List(),
      time: time,
      duration: duration,
    ));
  }

  @override
  Future<Uint8List> finish() async {
    finished = true;
    return utf8.encode('mp4');
  }

  @override
  Future<void> cancel() async => cancelled = true;
}
