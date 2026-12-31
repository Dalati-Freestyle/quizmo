/// Quizmo — a local-first, multi-device quiz platform.
///
/// The entry point stays intentionally thin: everything that matters lives in
/// `lib/core` (pure Dart domain and engine), `lib/backend` (embedded server)
/// and `lib/presentation` (Flutter UI).
library;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import 'core/net/room_keys.dart';
import 'presentation/app.dart';
import 'presentation/common/platform_media.dart';
import 'presentation/common/browser_exit_guard.dart';
import 'presentation/common/touch_age.dart';
import 'presentation/diagnostics/device_diagnostics.dart';
import 'presentation/room_code/room_key_storage.dart';
import 'presentation/spectator/tv_launch.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // A phone browser reloads the page when it runs out of memory (#216); the
  // default of 100 MB holds pictures nobody looks at any more.
  if (kIsWeb) {
    PaintingBinding.instance.imageCache.maximumSizeBytes = 64 << 20;
  }
  initializeDeviceDiagnostics();
  initializePlatformMedia();
  initializeBrowserExitGuard();
  initializeTouchAge();
  RoomKeys.storage = const SecureRoomKeyStorage();
  // Evaluated before `runApp`: Flutter Web rewrites the address bar once the
  // router starts, so `/tv` has to be read while the original URL is intact.
  runApp(QuizmoApp(startAsTv: isTvLaunchUri(Uri.base), launchUri: Uri.base));
}
