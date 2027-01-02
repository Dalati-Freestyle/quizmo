/// The camera of the Android app, through CameraX. The implementation is used
/// without the package `camera`, which would add its browser part to the web
/// player.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:camera_android_camerax/camera_android_camerax.dart';
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/widgets.dart';

import '../../common/qr_frame.dart';
import 'live_camera_types.dart';

/// Opens the camera on the back; asks for the permission first.
///
/// Throws a [CameraProblemException].
Future<LiveCamera> openLiveCamera() async {
  final platform = AndroidCameraCameraX();
  int? id;
  try {
    final cameras = await platform.availableCameras();
    if (cameras.isEmpty) {
      throw const CameraProblemException(CameraProblem.missing);
    }
    final camera = cameras.firstWhere(
      (camera) => camera.lensDirection == CameraLensDirection.back,
      orElse: () => cameras.first,
    );
    id = await platform.createCameraWithSettings(
      camera,
      const MediaSettings(resolutionPreset: ResolutionPreset.high),
    );
    final ready = platform.onCameraInitialized(id).first;
    await platform.initializeCamera(
      id,
      imageFormatGroup: ImageFormatGroup.yuv420,
    );
    final size = await ready.timeout(const Duration(seconds: 10));
    return _AppCamera(
      platform,
      id,
      Size(size.previewWidth, size.previewHeight),
    );
  } on CameraProblemException {
    rethrow;
  } on Object catch (error) {
    if (id != null) unawaited(platform.dispose(id).catchError((_) {}));
    throw CameraProblemException(
      error is CameraException && error.code.contains('AccessDenied')
          ? CameraProblem.refused
          : CameraProblem.failed,
    );
  }
}

class _AppCamera implements LiveCamera {
  _AppCamera(this._platform, this._id, this._size) {
    _frames = _platform
        .onStreamedFrameAvailable(_id)
        .listen((frame) => _latest = frame, onError: (_) {});
  }

  final CameraPlatform _platform;
  final int _id;

  /// As the sensor lies: wider than high.
  final Size _size;
  late final StreamSubscription<CameraImageData> _frames;

  /// Only the newest picture counts; the others are never looked at.
  CameraImageData? _latest;

  @override
  Widget buildPreview(BuildContext context) {
    final upright = MediaQuery.orientationOf(context) == Orientation.portrait;
    final size = upright ? _size.flipped : _size;
    return ClipRect(
      child: FittedBox(
        fit: BoxFit.cover,
        child: SizedBox.fromSize(
          size: size,
          child: _platform.buildPreview(_id),
        ),
      ),
    );
  }

  @override
  Future<QrFrame?> grab() async {
    final frame = _latest;
    _latest = null;
    if (frame == null || frame.planes.isEmpty) return null;
    // The first plane is the brightness. The sensor lies on its side, which a
    // QR code does not mind.
    return packedRows(
      frame.planes.first.bytes,
      width: frame.width,
      height: frame.height,
      bytesPerRow: frame.planes.first.bytesPerRow,
    );
  }

  @override
  Future<void> close() async {
    await _frames.cancel();
    await _platform.dispose(_id);
  }
}

/// The picture in [plane] without the filling bytes at the end of its rows, or
/// `null` when bytes are missing.
@visibleForTesting
QrFrame? packedRows(
  Uint8List plane, {
  required int width,
  required int height,
  required int bytesPerRow,
}) {
  // The last row may come without its filling.
  if (bytesPerRow < width ||
      plane.length < bytesPerRow * (height - 1) + width) {
    return null;
  }
  final brightness = Uint8List(width * height);
  for (var y = 0; y < height; y++) {
    brightness.setRange(y * width, (y + 1) * width, plane, y * bytesPerRow);
  }
  return (width: width, height: height, brightness: brightness);
}
