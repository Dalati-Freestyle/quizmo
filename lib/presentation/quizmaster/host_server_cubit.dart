/// Host side controller for the embedded server lifecycle.
library;

import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';

import '../../backend/server_contract.dart';
import '../../backend/server_launcher.dart';
import '../../backend/web_client_bundle.dart';
import '../../core/engine/guest_wifi_cubit.dart';
import '../../core/engine/quiz_engine_bloc.dart';
import '../../core/models/meme.dart' show MemeLibrary;
import '../../core/models/room_limits.dart';
import '../../core/net/lan_discovery.dart';
import '../discovery/lan_discovery_backend.dart';
import '../discovery/lan_host_list.dart' show lanDiscoveryProblemMessage;
import 'hosting/hosting_keepalive.dart';

/// Returns this host's `version+build`, or `null` when unknown.
typedef HostVersionLoader = Future<String?> Function();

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
    Future<bool> Function()? memeStreaming,
  }) : _engine = engine,
       _memeStreaming = memeStreaming,
       _roomLimits = roomLimits,
       _memeLibrary = memeLibrary,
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
      if (serverName != null && endpoint != null) {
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

  /// The host's experimental switch (#211), read when a room opens in the
  /// LAN; the internet relay never streams.
  final Future<bool> Function()? _memeStreaming;

  bool _streamsMemes = false;

  /// Tells [engine] whether this room streams meme pictures.
  void _applyMemeStreaming(QuizEngineBloc engine) {
    if (engine.state.game.meme == null) return;
    engine.add(SetMemeStreamingEvent(_streamsMemes));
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
      ),
    );

    try {
      await _teardown();
      final limits = await _roomLimits?.call() ?? const RoomLimits();
      final server = createEmbeddedServer(
        engine: _engine,
        serverName: serverName,
        webClient: _webClient,
        guestWifi: _guestWifi,
        limits: limits,
        memeLibrary: _memeLibrary,
      );
      _server = server;
      _logSubscription = server.logs.listen(_appendLog);
      final endpoint = await server.start(port: targetPort);
      _streamsMemes =
          endpoint.publicUri == null && (await _memeStreaming?.call() ?? false);
      _applyMemeStreaming(_engine);
      await _engine.persistRecovery?.call();
      emit(
        state.copyWith(
          status: HostServerStatus.running,
          endpoint: endpoint,
          port: endpoint.port,
          servesWebClient: server.servesWebClient,
          clearOutdatedWebClient: true,
        ),
      );
      // Android would freeze the app in the background (#211).
      await hostingStarted(
        title: 'Quizmo: $serverName',
        text: endpoint.lanUri.toString(),
      );
      if (server.servesWebClient) await _checkWebClientVersion();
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
    await _server?.dispose();
    _server = null;
  }

  void _appendLog(ServerLogEntry entry) {
    if (isClosed) return;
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
        logs: logs.length > maxLogLines
            ? logs.sublist(logs.length - maxLogLines)
            : logs,
      ),
    );
  }
}
