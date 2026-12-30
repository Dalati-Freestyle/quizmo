/// `dart:io` implementation of the embedded server factory.
library;

import 'dart:typed_data';

import '../core/diagnostics/diagnostics_collector.dart';
import '../core/engine/guest_wifi_cubit.dart';
import '../core/engine/quiz_engine_bloc.dart';
import '../core/models/meme.dart' show MemeLibrary;
import '../core/models/room_limits.dart';
import '../core/net/meme_server_store.dart' show MemeServerStore;
import 'embedded_server.dart';
import 'server_contract.dart';
import 'web_client_bundle.dart';

/// Whether this platform can host an embedded quiz server.
const bool embeddedServerSupported = true;

/// Default port used by the host dashboard.
const int defaultServerPort = kDefaultServerPort;

/// Creates a server that publishes the session owned by [engine].
///
/// [webClient] is the static Flutter Web player served at `/`, so a guest only
/// needs the LAN address to join. Pass `null` to run API-only.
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
}) => EmbeddedServer(
  engine: engine,
  serverName: serverName,
  webClient: webClient,
  guestWifi: guestWifi,
  limits: limits,
  memeLibrary: memeLibrary,
  diagnostics: diagnostics,
  fixedMemeSets: fixedMemeSets,
);
