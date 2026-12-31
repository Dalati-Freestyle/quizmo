/// Web stub of the embedded server factory.
///
/// Browsers cannot listen on a TCP port, so hosting is simply not available
/// there. The stub fails loudly instead of silently pretending to work.
library;

import 'dart:typed_data';

import '../core/diagnostics/diagnostics_collector.dart';
import '../core/engine/guest_wifi_cubit.dart';
import '../core/engine/quiz_engine_bloc.dart';
import '../core/models/meme.dart' show MemeLibrary;
import '../core/models/room_limits.dart';
import '../core/net/meme_server_store.dart' show MemeServerStore;
import 'server_contract.dart';
import 'web_client_bundle.dart';

/// Whether this platform can host an embedded quiz server.
const bool embeddedServerSupported = false;

/// Default port used by the host dashboard.
const int defaultServerPort = 8080;

/// Always throws: hosting requires a `dart:io` platform.
EmbeddedQuizServer createEmbeddedServer({
  required QuizEngineBloc engine,
  String serverName = 'Quizmo Host',
  WebClientBundle? webClient,
  GuestWifiCubit? guestWifi,
  RoomLimits limits = const RoomLimits(),
  Future<MemeLibrary> Function()? memeLibrary,
  // The fixed sets of the host's server (#228), installed apps only.
  Future<MemeServerStore?> Function()? fixedMemeSets,
  // Internet rooms only (#228); the local network is never encrypted.
  Uint8List? roomKey,
  DiagnosticsCollector? diagnostics,
}) => throw EmbeddedServerUnsupportedError(
  'Hosting is unavailable in the browser. Run the host on Android, iOS, '
  'macOS, Windows or Linux and join this browser tab as a player.',
);
