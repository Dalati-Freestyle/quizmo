/// What both kinds of [LiveCamera] have in common.
library;

import 'package:flutter/widgets.dart';

import '../../common/qr_frame.dart';

/// Why there is no picture of a camera.
enum CameraProblem {
  /// The person, the system or the server does not allow it.
  refused,

  /// This device has none.
  missing,

  /// Another app uses it, or something else went wrong.
  failed,
}

/// Opening the camera failed.
final class CameraProblemException implements Exception {
  /// Creates the exception.
  const CameraProblemException(this.problem);

  /// See [CameraProblem].
  final CameraProblem problem;

  @override
  String toString() => 'CameraProblemException(${problem.name})';
}

/// An open camera. Its pictures stay in memory and on this device.
abstract interface class LiveCamera {
  /// What the camera sees, filling the space it gets.
  Widget buildPreview(BuildContext context);

  /// The next picture, or `null` when there is none yet.
  Future<QrFrame?> grab();

  /// Switches the camera off.
  Future<void> close();
}
