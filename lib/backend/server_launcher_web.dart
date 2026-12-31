import 'dart:typed_data';

import '../core/diagnostics/diagnostics_collector.dart';
import '../core/engine/guest_wifi_cubit.dart';
import '../core/engine/quiz_engine_bloc.dart';
import '../core/models/meme.dart' show MemeLibrary;
import '../core/models/room_limits.dart';
import '../core/net/meme_server_store.dart' show MemeServerStore;
import 'relay_host.dart';
import 'server_contract.dart';
import 'web_client_bundle.dart';

const bool embeddedServerSupported = true;
const int defaultServerPort = 8080;

EmbeddedQuizServer createEmbeddedServer({
  required QuizEngineBloc engine,
  String serverName = 'Quizmo Host',
  WebClientBundle? webClient,
  GuestWifiCubit? guestWifi,
  RoomLimits limits = const RoomLimits(),
  Future<MemeLibrary> Function()? memeLibrary,
  // The fixed sets of this server (#228), once this browser has their key.
  Future<MemeServerStore?> Function()? fixedMemeSets,
  // Internet rooms only (#228); the local network is never encrypted.
  Uint8List? roomKey,
  DiagnosticsCollector? diagnostics,
}) => RelayHost(
  engine: engine,
  origin: Uri.parse(Uri.base.origin),
  serverName: serverName,
  limits: limits,
  roomKey: roomKey,
  memeLibrary: memeLibrary,
  fixedMemeSets: fixedMemeSets,
  diagnostics: diagnostics,
);
