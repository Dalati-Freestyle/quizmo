/// Host side controller for the embedded server lifecycle.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';

import '../../backend/relay_host.dart';
import '../../backend/server_contract.dart';
import '../../backend/server_launcher.dart';
import '../../backend/web_client_bundle.dart';
import '../../core/crypto/streaming_aead.dart' show randomBytes;
import '../../core/diagnostics/diagnostic_log.dart';
import '../../core/diagnostics/diagnostics_collector.dart';
import '../../core/engine/guest_wifi_cubit.dart';
import '../../core/engine/quiz_engine_bloc.dart';
import '../../core/models/meme.dart' show MemeLibrary;
import '../../core/models/room_limits.dart';
import '../../core/net/lan_discovery.dart';
import '../../core/net/meme_server_store.dart' show MemeServerStore;
import '../../core/net/origin_socket.dart';
import '../../core/net/relay_access.dart';
import '../../core/net/room_keys.dart';
import '../discovery/lan_discovery_backend.dart';
import '../discovery/lan_host_list.dart' show lanDiscoveryProblemMessage;
import 'hosting/hosting_keepalive.dart';

/// Returns this host's `version+build`, or `null` when unknown.
typedef HostVersionLoader = Future<String?> Function();

/// Where an installed app opens the next room (#229): `null` for the local
/// network, otherwise the server with the sign-in as it is stored now.
/// Throws a [StateError] with a message when no server is set up.
typedef RelayAccessLoader = Future<RelayAccess?> Function();

/// What the host reads when the server cannot open a room for the app.
String? relayProbeMessage(RelayProbe probe) => switch (probe) {
  RelayProbe.ready => null,
  RelayProbe.signInNeeded => 'Der Server verlangt eine Anmeldung. Melde die App dort an und versuch es noch einmal.',
  RelayProbe.passwordNeeded => 'Der Server verlangt einen Benutzernamen und ein Passwort, oder sie stimmen nicht.',
  RelayProbe.tooOld => 'Dieser Quizmo-Server ist zu alt für Spiele aus der App. Er braucht mindestens Version 1.11.0.',
  RelayProbe.notQuizmo => 'Unter dieser Adresse antwortet kein Quizmo-Server.',
  RelayProbe.unreachable => 'Der Server ist nicht erreichbar. Prüfe die Adresse und deine Internetverbindung.',
};

/// Lifecycle of the embedded server.
enum HostServerStatus {
  /// Not listening.
  stopped,

  /// Binding the port.
  starting,

  /// Listening and accepting clients.
  running,

  /// The last start attempt failed.
  failed,
}

/// UI state of the server control card.
final class HostServerState extends Equatable {
  /// Creates a server control state.
  const HostServerState({
    this.status = HostServerStatus.stopped,
    this.endpoint,
    this.port = defaultServerPort,
    this.error,
    this.logs = const [],
    this.servesWebClient = false,
    this.reconnecting = false,
    this.signInNeeded = false,
    this.memeUpload,
    this.outdatedWebClientVersion,
  });

  /// Current lifecycle position.
  final HostServerStatus status;

  /// Where the running server can be reached.
  final ServerEndpoint? endpoint;

  /// Port the next start attempt will use.
  final int port;

  /// Message of the last failure.
  final String? error;

  /// Most recent diagnostic lines, newest last.
  final List<ServerLogEntry> logs;

  /// Whether guests can join by simply opening [endpoint] in a browser.
  final bool servesWebClient;

  /// Version of the served web player when it differs from this host's own
  /// version, i.e. the packed bundle is stale and TV screens and browser
  /// players miss newer features. `null` when it matches or is unknown.
  final String? outdatedWebClientVersion;

  /// Whether an internet host lost its connection and is on its way back
  /// into the same room; [endpoint] stays valid.
  final bool reconnecting;

  /// Whether the internet server refuses this app until it signs in (again).
  final bool signInNeeded;

  /// How far the meme pictures of an encrypted room are on their way to the
  /// server (#228); `null` while none was needed.
  final MemeUploadState? memeUpload;

  /// Whether hosting is possible on this platform at all.
  bool get isSupported => embeddedServerSupported;

  /// Returns a copy with the given fields replaced.
  HostServerState copyWith({
    HostServerStatus? status,
    ServerEndpoint? endpoint,
    int? port,
    String? error,
    List<ServerLogEntry>? logs,
    bool? servesWebClient,
    bool? reconnecting,
    bool? signInNeeded,
    MemeUploadState? memeUpload,
    String? outdatedWebClientVersion,
    bool clearOutdatedWebClient = false,
    bool clearEndpoint = false,
    bool clearError = false,
  }) => HostServerState(
    status: status ?? this.status,
    endpoint: clearEndpoint ? null : endpoint ?? this.endpoint,
    port: port ?? this.port,
    error: clearError ? null : error ?? this.error,
    logs: logs ?? this.logs,
    servesWebClient: servesWebClient ?? this.servesWebClient,
    reconnecting: reconnecting ?? this.reconnecting,
    signInNeeded: signInNeeded ?? this.signInNeeded,
    // Belongs to the open room.
    memeUpload: clearEndpoint ? null : memeUpload ?? this.memeUpload,
    outdatedWebClientVersion: clearOutdatedWebClient
        ? null
        : outdatedWebClientVersion ?? this.outdatedWebClientVersion,
  );

  @override
  List<Object?> get props => [
    status,
    endpoint,
    port,
    error,
    logs,
    servesWebClient,
    reconnecting,
    signInNeeded,
    memeUpload,
    outdatedWebClientVersion,
  ];
}

/// Starts and stops the embedded host and mirrors its log feed.
class HostServerCubit extends Cubit<HostServerState> {
  /// Creates a controller that publishes the session owned by [engine].
  ///
  /// [webClient] is handed to the server so guests can load the Flutter Web
  /// player straight from the host; `null` keeps the host API-only.
  HostServerCubit({
    required QuizEngineBloc engine,
    this.serverName = 'Quizmo Host',
    WebClientBundle? webClient,
    LanDiscoveryCubit? discovery,
    GuestWifiCubit? guestWifi,
    HostVersionLoader? appVersion,
    Future<RoomLimits> Function()? roomLimits,
    Future<MemeLibrary> Function()? memeLibrary,
    Future<MemeServerStore?> Function()? fixedMemeSets,
    Future<bool> Function()? memeStreaming,
    RelayAccessLoader? relayAccess,
    Future<bool> Function()? encryptRoom,
    Future<RelayProbe> Function(RelayAccess)? probe,
    DiagnosticsCollector? diagnostics,
  }) : diagnostics = diagnostics ?? DiagnosticsCollector(),
       _engine = engine,
       _relayAccess = relayAccess,
       _encryptRoom = encryptRoom,
       _probe = probe ?? probeRelay,
       _memeStreaming = memeStreaming,
       _roomLimits = roomLimits,
       _memeLibrary = memeLibrary,
       _fixedMemeSets = fixedMemeSets,
       _webClient = webClient,
       _appVersion = appVersion,
       _guestWifi = guestWifi,
       _discovery =
           discovery ?? LanDiscoveryCubit(backend: createLanDiscoveryBackend()),
       super(const HostServerState()) {
    _discoverySubscription = _discovery.stream.listen((state) {
      if (state.problem case final problem?) {
        _appendLog(
          ServerLogEntry(
            level: ServerLogLevel.warning,
            message:
                '${lanDiscoveryProblemMessage(problem)}'
                '${state.details == null ? "" : "\n${state.details}"}',
            atMicros: DateTime.now().microsecondsSinceEpoch,
          ),
        );
      } else if (state.publishedName case final name?) {
        _appendLog(
          ServerLogEntry(
            level: ServerLogLevel.info,
            message: 'LAN host published as "$name".',
            atMicros: DateTime.now().microsecondsSinceEpoch,
          ),
        );
      }
    });
  }

  /// The technical logs of the lobby (#227); stays while the server is
  /// stopped and when the lobby moves on.
  final DiagnosticsCollector diagnostics;

  /// Friendly name announced to clients.
  String serverName;

  /// Maximum number of log lines retained for the dashboard.
  static const int maxLogLines = 100;

  QuizEngineBloc _engine;

  /// Serves [engine], the next quiz of the same lobby (#141, #143): the
  /// address, the QR codes and every open connection stay.
  Future<void> replaceEngine(QuizEngineBloc engine, {String? serverName}) {
    return _lifecycle = _lifecycle.then((_) async {
      _engine = engine;
      if (serverName != null) this.serverName = serverName;
      if (state.status == HostServerStatus.running) {
        _applyMemeStreaming(engine);
      }
      await _server?.replaceEngine(engine, serverName: serverName);
      final endpoint = state.endpoint;
      if (serverName != null &&
          endpoint != null &&
          endpoint.publicUri == null) {
        // The LAN discovery announces the name of the quiz on stage.
        await _discovery.publish(name: serverName, port: endpoint.port);
      }
    });
  }

  final GuestWifiCubit? _guestWifi;

  /// Reads the host's room size (#152) before every start; without it a
  /// room has the default size.
  final Future<RoomLimits> Function()? _roomLimits;

  /// The host's meme library: the LAN server offers the party's sets from it
  /// to players who lack them (#209).
  final Future<MemeLibrary> Function()? _memeLibrary;

  /// The fixed sets of the host's server (#228), installed apps only.
  final Future<MemeServerStore?> Function()? _fixedMemeSets;

  /// The host's experimental switch (#211), read when a room opens in the
  /// LAN; the internet relay never streams.
  final Future<bool> Function()? _memeStreaming;

  /// Installed apps only: a browser always hosts on the server of its page.
  final RelayAccessLoader? _relayAccess;
  final Future<RelayProbe> Function(RelayAccess) _probe;

  /// The host's experimental switch for encrypted internet rooms (#228),
  /// read when a room opens. The local network is never encrypted.
  final Future<bool> Function()? _encryptRoom;

  /// The server of the open room, with the sign-in read last.
  RelayAccess? _relay;

  /// Creates the internet host for [access] after asking the server.
  Future<EmbeddedQuizServer> _createRelayHost(
    RelayAccess access,
    RoomLimits limits,
    Uint8List? roomKey,
  ) async {
    final probe = await _probe(access);
    if (relayProbeMessage(probe) case final message?) {
      emit(state.copyWith(signInNeeded: _wantsSignIn(probe)));
      throw StateError(message);
    }
    _relay = access;
    RelaySignIns.use(access);
    return RelayHost(
      engine: _engine,
      origin: access.origin,
      serverName: serverName,
      limits: limits,
      roomKey: roomKey,
      memeLibrary: _memeLibrary,
      fixedMemeSets: _fixedMemeSets,
      diagnostics: diagnostics,
      connect: (uri) => connectWithOrigin(
        uri,
        access.origin,
        headers: (_relay ?? access).headers,
      ),
      onReconnectFailed: _checkSignIn,
    );
  }

  static bool _wantsSignIn(RelayProbe probe) =>
      probe == RelayProbe.signInNeeded || probe == RelayProbe.passwordNeeded;

  /// The way back into the room failed: is the sign-in over? A new one is
  /// used by the next attempt, the room and its link stay.
  Future<void> _checkSignIn() async {
    final open = _relay;
    if (open == null) return;
    var access = open;
    try {
      final stored = await _relayAccess?.call();
      // The room stays on its server, whatever the settings say meanwhile.
      if (stored != null && stored.origin == open.origin) access = stored;
    } on Object {
      // The settings cannot be read: go on with the sign-in at hand.
    }
    if (_relay == null) return;
    _relay = access;
    RelaySignIns.use(access);
    final needed = _wantsSignIn(await _probe(access));
    if (isClosed || _relay == null) return;
    if (needed != state.signInNeeded) {
      emit(state.copyWith(signInNeeded: needed));
    }
  }

  /// The open encrypted room.
  Uri? _sealedRoom;

  bool _streamsMemes = false;
  StreamSubscription<MemeUploadState>? _memeUploads;

  /// Whether devices without the sets get the pictures: in the LAN when the
  /// host switched it on or plays fixed sets nobody else can have, in an encrypted room as long as the server takes
  /// them (#228), never through a server that could read them.
  bool _sendsMemes(QuizEngineBloc engine) => switch (_server) {
    final RelayHost relay => relay.carriesMemePictures,
    _ => _streamsMemes || engine.state.game.meme!.usesServerSets,
  };

  /// Tells [engine] whether this room streams meme pictures.
  void _applyMemeStreaming(QuizEngineBloc engine) {
    if (engine.state.game.meme == null) return;
    engine.add(SetMemeStreamingEvent(_sendsMemes(engine)));
  }

  /// The size of the open room, or `null` while no room is open. Behind an
  /// internet relay never more than the relay serves.
  RoomLimits? get roomLimits => _server?.limits;
  final WebClientBundle? _webClient;
  final HostVersionLoader? _appVersion;
  final LanDiscoveryCubit _discovery;
  StreamSubscription<LanDiscoveryState>? _discoverySubscription;
  EmbeddedQuizServer? _server;
  StreamSubscription<ServerLogEntry>? _logSubscription;
  Future<void> _lifecycle = Future.value();
  bool _closing = false;

  /// Liveness of the open sockets, for the technical check.
  List<ConnectionHealth> get connectionHealth =>
      _server?.connectionHealth ?? const [];

  /// The running device check of the technical check, or `null`.
  DeviceCheckStatus? get deviceCheck => _server?.deviceCheck;

  /// Asks every player device to confirm itself by a tap.
  DeviceCheckStatus? startDeviceCheck() => _server?.startDeviceCheck();

  /// Ends the device check on every player device.
  void stopDeviceCheck() => _server?.stopDeviceCheck();

  /// Binds the server to [port].
  Future<void> start({int? port}) {
    if (_closing) return _lifecycle;
    return _lifecycle = _lifecycle.then((_) => _start(port: port));
  }

  Future<void> _start({int? port}) async {
    if (state.status == HostServerStatus.running ||
        state.status == HostServerStatus.starting) {
      return;
    }
    final targetPort = port ?? state.port;
    emit(
      state.copyWith(
        status: HostServerStatus.starting,
        port: targetPort,
        clearError: true,
        signInNeeded: false,
      ),
    );

    try {
      await _teardown();
      // Every room has a key of its own: its code goes on the TV only when
      // the host says so again.
      _engine.add(const SetTvRoomCodeEvent(false));
      final limits = await _roomLimits?.call() ?? const RoomLimits();
      final relay = await _relayAccess?.call();
      final roomKey = await _encryptRoom?.call() ?? false
          ? randomBytes(32)
          : null;
      final server = relay != null
          ? await _createRelayHost(relay, limits, roomKey)
          : createEmbeddedServer(
              engine: _engine,
              serverName: serverName,
              webClient: _webClient,
              guestWifi: _guestWifi,
              limits: limits,
              memeLibrary: _memeLibrary,
              fixedMemeSets: _fixedMemeSets,
              roomKey: roomKey,
              diagnostics: diagnostics,
            );
      _server = server;
      _logSubscription = server.logs.listen(_appendLog);
      if (server is RelayHost) {
        _memeUploads = server.memeUploads.listen((upload) {
          if (!isClosed) emit(state.copyWith(memeUpload: upload));
        });
      }
      final endpoint = await server.start(port: targetPort);
      if (endpoint.publicUri case final room? when roomKey != null) {
        RoomKeys.use(room, roomKey);
        _sealedRoom = room;
      }
      _streamsMemes =
          endpoint.publicUri == null && (await _memeStreaming?.call() ?? false);
      _applyMemeStreaming(_engine);
      await _engine.persistRecovery?.call();
      emit(
        state.copyWith(
          status: HostServerStatus.running,
          endpoint: endpoint,
          // The port field belongs to the local network.
          port: relay == null ? endpoint.port : null,
          servesWebClient: server.servesWebClient,
          clearOutdatedWebClient: true,
        ),
      );
      // Android would freeze the app in the background (#211).
      await hostingStarted(
        title: 'Quizmo: $serverName',
        // Never the invitation of an internet room: its link is a secret.
        text: endpoint.publicUri?.host ?? endpoint.lanUri.toString(),
      );
      // An internet server delivers a web player of its own.
      if (server.servesWebClient && relay == null) {
        await _checkWebClientVersion();
      }
      if (endpoint.publicUri == null) {
        await _discovery.publish(name: serverName, port: endpoint.port);
      }
    } on Object catch (error) {
      await _teardown();
      emit(
        state.copyWith(
          status: HostServerStatus.failed,
          error: error is StateError ? error.message : '$error',
          clearEndpoint: true,
          servesWebClient: false,
          reconnecting: false,
          clearOutdatedWebClient: true,
        ),
      );
      diagnostics.hostLog.addError(
        error,
        null,
        kind: DiagnosticKind.server,
        prefix: 'The room could not be opened',
      );
    }
  }

  /// Stops the server and releases the port.
  Future<void> stop() {
    if (_closing) return _lifecycle;
    return _lifecycle = _lifecycle.then((_) => _stop());
  }

  Future<void> _stop() async {
    await _teardown();
    emit(
      state.copyWith(
        status: HostServerStatus.stopped,
        clearEndpoint: true,
        servesWebClient: false,
        reconnecting: false,
        signInNeeded: false,
        clearOutdatedWebClient: true,
      ),
    );
  }

  @override
  Future<void> close() async {
    _closing = true;
    await _lifecycle;
    await _teardown();
    await _discoverySubscription?.cancel();
    await _discovery.close();
    await diagnostics.dispose();
    return super.close();
  }

  Future<void> setDiscoverySuspended(bool suspended) =>
      _discovery.setSuspended(suspended);

  /// Warns when the packed web player was built for another app version.
  ///
  /// The player is a separate Flutter Web build zipped into the host. A host
  /// built without re-running `tool/bundle_web_client.dart` keeps serving the
  /// old one, so e.g. TV screens lack features the built-in preview shows.
  Future<void> _checkWebClientVersion() async {
    final bundle = _webClient;
    final loadAppVersion = _appVersion;
    if (bundle == null || loadAppVersion == null) return;
    final String? app;
    try {
      app = await loadAppVersion();
    } on Object {
      return;
    }
    final web = await readWebClientVersion(bundle);
    if (isClosed || app == null || web == null || app == web) return;
    emit(state.copyWith(outdatedWebClientVersion: web));
    _appendLog(
      ServerLogEntry(
        level: ServerLogLevel.warning,
        message:
            'The bundled web player is version $web, this host is $app. '
            'Browser players and TV screens run the old version. Run '
            '`dart run tool/bundle_web_client.dart` and rebuild the host.',
        atMicros: DateTime.now().microsecondsSinceEpoch,
      ),
    );
  }

  Future<void> _teardown() async {
    if (_server != null) await hostingStopped();
    await _discovery.stop();
    await _logSubscription?.cancel();
    _logSubscription = null;
    await _memeUploads?.cancel();
    _memeUploads = null;
    await _server?.dispose();
    _server = null;
    if (_sealedRoom case final room?) RoomKeys.use(room, null);
    _sealedRoom = null;
    if (_relay != null) RelaySignIns.use(null);
    _relay = null;
  }

  void _appendLog(ServerLogEntry entry) {
    if (isClosed) return;
    diagnostics.hostLog.add(
      DiagnosticKind.server,
      entry.message,
      level: switch (entry.level) {
        ServerLogLevel.info => DiagnosticLevel.info,
        ServerLogLevel.warning => DiagnosticLevel.warning,
        ServerLogLevel.error => DiagnosticLevel.error,
      },
    );
    if (entry.level == ServerLogLevel.error &&
        _server?.isRunning == false &&
        state.status == HostServerStatus.running) {
      unawaited(_discovery.stop());
      emit(
        state.copyWith(
          status: HostServerStatus.failed,
          error: entry.message,
          clearEndpoint: true,
          servesWebClient: false,
          reconnecting: false,
          clearOutdatedWebClient: true,
        ),
      );
    }
    final logs = [...state.logs, entry];
    emit(
      state.copyWith(
        reconnecting: _server?.isReconnecting ?? false,
        signInNeeded: _server?.isReconnecting ?? false
            ? state.signInNeeded
            : false,
        logs: logs.length > maxLogLines
            ? logs.sublist(logs.length - maxLogLines)
            : logs,
      ),
    );
  }
}
