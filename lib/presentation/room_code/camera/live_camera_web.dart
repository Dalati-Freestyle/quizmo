/// The camera of a phone in its browser.
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import '../../common/qr_frame.dart';
import 'live_camera_types.dart';

/// Longest side of a picture that is searched. The browser has no second
/// thread for it, so larger ones would make the page stutter.
const _longest = 1024;

/// Opens the camera on the back; the browser asks for the permission.
///
/// Throws a [CameraProblemException].
Future<LiveCamera> openLiveCamera() async {
  final opened = Completer<web.MediaStream>();
  try {
    final asked = web.window.navigator.mediaDevices.getUserMedia(
      web.MediaStreamConstraints(
        audio: false.toJS,
        video:
            {
                  'facingMode': {'ideal': 'environment'},
                  'width': {'ideal': 1920},
                  'height': {'ideal': 1080},
                }.jsify()!
                as JSObject,
      ),
    );
    // `then` instead of `toDart`: the name of the error is needed, in
    // JavaScript as well as in WebAssembly.
    (asked as JSObject).callMethod<JSAny?>(
      'then'.toJS,
      ((web.MediaStream stream) => opened.complete(stream)).toJS,
      ((JSObject error) {
        final name = error.getProperty<JSAny?>('name'.toJS).dartify();
        opened.completeError(
          CameraProblemException(switch (name) {
            'NotAllowedError' || 'SecurityError' => CameraProblem.refused,
            'NotFoundError' || 'OverconstrainedError' => CameraProblem.missing,
            _ => CameraProblem.failed,
          }),
        );
      }).toJS,
    );
  } on Object {
    throw const CameraProblemException(CameraProblem.failed);
  }
  return _WebCamera(await opened.future);
}

class _WebCamera implements LiveCamera {
  _WebCamera(this._stream) {
    _video
      // iPhones play it inside of the page only this way.
      ..setAttribute('playsinline', '')
      ..muted = true
      ..autoplay = true
      ..srcObject = _stream;
    _video.style
      ..width = '100%'
      ..height = '100%'
      ..objectFit = 'cover'
      ..pointerEvents = 'none';
  }

  final web.MediaStream _stream;
  final _video = web.HTMLVideoElement();
  final _canvas = web.HTMLCanvasElement();
  late final _context =
      _canvas.getContext('2d', {'willReadFrequently': true}.jsify())!
          as web.CanvasRenderingContext2D;
  bool _close = false;

  void _play() {
    // Refused or interrupted: the next attempt to grab tries again.
    (_video.play() as JSObject).callMethod<JSAny?>(
      'catch'.toJS,
      ((JSAny? _) {}).toJS,
    );
  }

  @override
  Widget buildPreview(BuildContext context) => HtmlElementView.fromTagName(
    tagName: 'div',
    onElementCreated: (element) {
      (element as web.HTMLElement).append(_video);
      _play();
    },
  );

  @override
  Future<QrFrame?> grab() async {
    final (width, height) = (_video.videoWidth, _video.videoHeight);
    if (_video.paused) _play();
    if (_video.readyState < 2 || width == 0 || height == 0) return null;
    // In turns the whole picture and its middle in full detail, where a small
    // code on a TV far away is still sharp.
    _close = !_close;
    final part = _close && math.max(width, height) > _longest ? 2 : 1;
    final (w, h) = (width ~/ part, height ~/ part);
    final scale = math.min(1.0, _longest / math.max(w, h));
    final (toWidth, toHeight) = ((w * scale).round(), (h * scale).round());
    if (_canvas.width != toWidth || _canvas.height != toHeight) {
      _canvas
        ..width = toWidth
        ..height = toHeight;
    }
    _context.drawImage(
      _video,
      (width - w) / 2,
      (height - h) / 2,
      w,
      h,
      0,
      0,
      toWidth,
      toHeight,
    );
    final rgba = _context.getImageData(0, 0, toWidth, toHeight).data.toDart;
    final brightness = Uint8List(toWidth * toHeight);
    for (var i = 0, at = 0; i < brightness.length; i++, at += 4) {
      brightness[i] = (rgba[at] + 2 * rgba[at + 1] + rgba[at + 2]) >> 2;
    }
    return (width: toWidth, height: toHeight, brightness: brightness);
  }

  @override
  Future<void> close() async {
    for (final track in _stream.getTracks().toDart) {
      track.stop();
    }
    _video
      ..srcObject = null
      ..remove();
  }
}
