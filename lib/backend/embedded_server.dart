/// The embedded HTTP and web socket host.
///
/// This file is `dart:io` only. It is never reachable from a Flutter Web build
/// because the presentation layer obtains its instance through
/// `server_launcher.dart`, which swaps in a stub for the browser.
///
/// ## Routes
///
/// | Method   | Path             | Purpose                                   |
/// | -------- | ---------------- | ----------------------------------------- |
/// | GET      | `/api/health`    | Liveness probe and server identification  |
/// | POST     | `/api/sync-time` | NTP style clock handshake                 |
/// | GET      | `/api/state`     | Redacted snapshot (polling fallback)      |
/// | GET      | `/ws`            | Web socket upgrade for live play          |
/// | GET/HEAD | `/<anything>`    | The bundled Flutter Web player            |
///
/// The catch-all is registered last, so the API always wins. When no web client
/// bundle is supplied — or the bundle turns out to be empty — the fallback
/// serves a small placeholder page that points at the API instead.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

import '../core/diagnostics/diagnostics_collector.dart';
import '../core/engine/guest_wifi_cubit.dart';
import '../core/engine/quiz_engine_bloc.dart';
import '../core/models/room_limits.dart';
import '../core/sync/clock.dart';
import '../core/net/meme_server_store.dart' show MemeServerStore;
import 'handlers/api_handlers.dart';
import 'handlers/cors_middleware.dart';
import 'handlers/meme_archive_handler.dart';
import 'handlers/player_credential.dart';
import 'handlers/socket_handlers.dart';
import 'handlers/static_handlers.dart';
import 'lan_addresses.dart';
import 'meme_archive_offer_io.dart';
import 'meme_picture_route_io.dart';
import 'server_contract.dart';
import 'web_client_bundle.dart';

/// Default port of the embedded host.
const int kDefaultServerPort = 8080;

/// A quiz host that runs inside the Flutter app process.
class EmbeddedServer implements EmbeddedQuizServer {
  /// Creates a server that serves the session owned by [engine].
  ///
  /// [webClient] supplies the static Flutter Web player that guests load in
  /// their browser. Leaving it `null` keeps the host API-only.
  EmbeddedServer({
    required QuizEngineBloc engine,
    this.serverName = 'Quizmo Host',
    NowMicros now = steadyNowMicros,
    WebClientBundle? webClient,
    GuestWifiCubit? guestWifi,
    RoomLimits limits = const RoomLimits(),
    this.joinLine = true,
    MemeLibraryLoader? memeLibrary,
    Future<MemeServerStore?> Function()? fixedMemeSets,
    this.diagnostics,
  }) : _engine = engine,
       _now = now,
       _webClient = webClient,
       _guestWifi = guestWifi,
       _limits = limits {
    if (memeLibrary != null) {
      _memeOffer = FileMemeArchiveOffer(
        game: () => _engine.state.game,
        library: memeLibrary,
      );
      _memePictures = MemePictureRoute(
        engine: () => _engine,
        library: memeLibrary,
        fixedSets: fixedMemeSets,
      );
    }
  }

  /// Meme pictures for devices without the sets (experimental, #211).
  MemePictureRoute? _memePictures;

  /// The meme sets of the party on stage for players in the LAN (#209).
  FileMemeArchiveOffer? _memeOffer;

  /// See `SocketHub.joinLine`: off only in the load test.
  final bool joinLine;

  /// Collects the technical logs of the devices (#227).
  final DiagnosticsCollector? diagnostics;

  RoomLimits _limits;

  @override
  RoomLimits get limits => _hub?.limits ?? _limits;

  @override
  set limits(RoomLimits value) {
    _limits = value;
    _hub?.limits = value;
  }

  /// Friendly name announced to clients.
  String serverName;

  QuizEngineBloc _engine;

  /// The routes of the engine on stage; rebuilt when the lobby moves on to
  /// the next quiz ([replaceEngine]) while the socket stays bound.
  Handler? _routes;
  final NowMicros _now;
  final WebClientBundle? _webClient;

  /// Guest Wi-Fi announced to TV screens on this LAN.
  final GuestWifiCubit? _guestWifi;
  final StreamController<ServerLogEntry> _logs =
      StreamController<ServerLogEntry>.broadcast();

  HttpServer? _httpServer;
  SocketHub? _hub;
  ServerEndpoint? _endpoint;
  bool _servesWebClient = false;

  @override
  bool get isReconnecting => false;

  @override
  bool get isRunning => _httpServer != null;

  @override
  ServerEndpoint? get endpoint => _endpoint;

  @override
  int get connectionCount => _hub?.connectionCount ?? 0;

  @override
  List<ConnectionHealth> get connectionHealth =>
      _hub?.connectionHealth ?? const [];

  @override
  DeviceCheckStatus? get deviceCheck => _hub?.deviceCheck;

  @override
  DeviceCheckStatus? startDeviceCheck() => _hub?.startDeviceCheck();

  @override
  void stopDeviceCheck() => _hub?.stopDeviceCheck();

  @override
  Stream<ServerLogEntry> get logs => _logs.stream;

  /// Whether a non-empty web player bundle is being served at `/`.
  @override
  bool get servesWebClient => _servesWebClient;

  @override
  Future<ServerEndpoint> start({int port = kDefaultServerPort}) async {
    if (isRunning) return _endpoint!;

    final hub = SocketHub(
      engine: _engine,
      serverName: serverName,
      now: _now,
      onLog: _emitLog,
      guestWifi: _guestWifi,
      memePictures: _memePictures != null,
      limits: _limits,
      joinLine: joinLine,
      diagnostics: diagnostics,
    );
    _hub = hub;

    final webClient = await _buildWebClientHandler();
    _webClientHandler = webClient;
    _routes = _buildRoutes(hub, webClient);

    final handler = const Pipeline()
        .addMiddleware(corsMiddleware())
        .addHandler((request) => _routes!(request));

    try {
      _httpServer = await shelf_io.serve(
        handler,
        InternetAddress.anyIPv4,
        port,
        shared: true,
      );
    } on Object catch (error) {
      await hub.close();
      _hub = null;
      _log(ServerLogLevel.error, 'Could not bind to port $port: $error');
      rethrow;
    }

    final endpoint = ServerEndpoint(
      port: _httpServer!.port,
      addresses: await _localAddresses(),
      recoverySessionId: _engine.recoverySessionId,
    );
    _endpoint = endpoint;
    _log(ServerLogLevel.info, 'Listening on port ${endpoint.port}.');
    if (_servesWebClient) {
      _log(
        ServerLogLevel.info,
        'Players can open the address shown on the host dashboard in a browser.',
      );
    }
    return endpoint;
  }

  Handler? _webClientHandler;

  Handler _buildRoutes(SocketHub hub, Handler webClient) {
    final router = buildApiRouter(
      engine: _engine,
      serverName: serverName,
      now: _now,
    )..get('/ws', hub.handler);
    router
      ..get(
        '/api/memes/archive',
        (Request request) => handleMemeArchive(
          request,
          _memeOffer,
          file: false,
          joined: joinedPlayerOf(request, _engine) != null,
        ),
      )
      ..get(
        '/api/memes/picture/<id>',
        (Request request, String id) =>
            _memePictures?.handle(request, id) ??
            Response.notFound('Not found'),
      )
      ..get(
        '/api/memes/archive/file',
        (Request request) => handleMemeArchive(
          request,
          _memeOffer,
          file: true,
          joined: joinedPlayerOf(request, _engine) != null,
        ),
      );
    // Registered last so that `/api/**` and `/ws` keep priority over the
    // single page application fallback inside the static handler.
    router.all('/<path|.*>', (Request request) {
      // The TV shows the bare address for typing it in. It means this game,
      // so it leads to the join form like the QR code, not to the main menu.
      final session = _endpoint?.recoverySessionId;
      if (session != null &&
          _servesWebClient &&
          request.method == 'GET' &&
          request.url.path.isEmpty &&
          request.url.query.isEmpty) {
        return Response.found(
          Uri(path: '/', queryParameters: {'session': session}),
          headers: const {'cache-control': 'no-store'},
        );
      }
      return webClient(request);
    });
    return router.call;
  }

  @override
  Future<void> replaceEngine(
    QuizEngineBloc engine, {
    String? serverName,
  }) async {
    _engine = engine;
    if (serverName != null) this.serverName = serverName;
    final hub = _hub;
    if (hub == null) return;
    await hub.replaceEngine(engine, serverName: serverName);
    _routes = _buildRoutes(hub, _webClientHandler!);
    _log(ServerLogLevel.info, 'The lobby moved on to the next quiz.');
  }

  @override
  Future<void> stop() async {
    await _hub?.close();
    _hub = null;
    await _httpServer?.close(force: true);
    _httpServer = null;
    _endpoint = null;
    _servesWebClient = false;
    await _memeOffer?.dispose();
    _log(ServerLogLevel.info, 'Server stopped.');
  }

  @override
  Future<void> dispose() async {
    await stop();
    await _logs.close();
  }

  /// Resolves the handler for the `/` catch-all route.
  ///
  /// The bundle is prepared eagerly so that a broken or missing archive is
  /// reported once at startup rather than on every request.
  Future<Handler> _buildWebClientHandler() async {
    final bundle = _webClient;
    if (bundle == null) {
      _log(
        ServerLogLevel.info,
        'No web client bundle configured — serving the API only.',
      );
      return _placeholderHandler;
    }

    int fileCount;
    try {
      fileCount = await bundle.prepare();
    } on Object catch (error) {
      _log(
        ServerLogLevel.error,
        'Web client bundle (${bundle.description}) failed to load: $error',
      );
      return _placeholderHandler;
    }

    if (fileCount == 0) {
      _log(
        ServerLogLevel.warning,
        'Web client bundle (${bundle.description}) is empty. Run '
        '`dart run tool/bundle_web_client.dart` to pack the Flutter Web build.',
      );
      return _placeholderHandler;
    }

    _servesWebClient = true;
    _log(
      ServerLogLevel.info,
      'Serving $fileCount web client files from ${bundle.description}.',
    );
    return createWebClientHandler(bundle);
  }

  /// Answers the `/` catch-all when no web player is available.
  Response _placeholderHandler(Request request) {
    if (request.url.path.isNotEmpty) {
      return Response.notFound('Not found: /${request.url.path}');
    }
    return Response.ok(
      '<!DOCTYPE html>'
      '<html lang="en"><head><meta charset="utf-8">'
      '<meta name="viewport" content="width=device-width,initial-scale=1">'
      '<title>${_escape(serverName)}</title></head>'
      '<body style="font-family:system-ui;margin:0;display:grid;'
      'place-items:center;min-height:100vh;background:#111;color:#eee">'
      '<main style="max-width:32rem;padding:2rem;text-align:center">'
      '<h1>${_escape(serverName)}</h1>'
      '<p>This host is running, but the web player has not been bundled '
      'into the app. Join with the Quizmo app, or rebuild the host after '
      'running <code>dart run tool/bundle_web_client.dart</code>.</p>'
      '<p><a style="color:#8ea1ff" href="/api/health">/api/health</a></p>'
      '</main></body></html>',
      headers: const {
        'content-type': 'text/html; charset=utf-8',
        'cache-control': 'no-store',
      },
    );
  }

  static String _escape(String value) =>
      const HtmlEscape(HtmlEscapeMode.element).convert(value);

  /// Collects every IPv4 address the host is reachable at, best candidate
  /// first.
  ///
  /// Ordering matters: a phone on Wi-Fi *and* mobile data reports several
  /// addresses, and only the Wi-Fi one is routable for a guest. Handing out
  /// the mobile `192.0.0.x` translation address instead produces a connection
  /// timeout that looks exactly like a firewall problem. See
  /// `lan_addresses.dart` for the ranking.
  ///
  /// Enumeration can be denied by the platform (for example without the local
  /// network entitlement on iOS), in which case loopback is still returned so
  /// an on-device demo keeps working.
  Future<List<String>> _localAddresses() async {
    final candidates = <LanAddressCandidate>[];
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
        includeLinkLocal: false,
      );
      for (final interface in interfaces) {
        for (final address in interface.addresses) {
          candidates.add(
            LanAddressCandidate(
              address: address.address,
              interfaceName: interface.name,
            ),
          );
        }
      }
    } on Object catch (error) {
      _log(ServerLogLevel.warning, 'Interface enumeration failed: $error');
    }

    final addresses = sortLanAddresses(candidates);
    if (candidates.length > 1) {
      _log(
        ServerLogLevel.info,
        'Reachable at ${addresses.join(', ')} — '
        'announcing ${addresses.first}.',
      );
    }
    return addresses;
  }

  void _log(ServerLogLevel level, String message) => _emitLog(
    ServerLogEntry(level: level, message: message, atMicros: _now()),
  );

  void _emitLog(ServerLogEntry entry) {
    if (!_logs.isClosed) _logs.add(entry);
  }
}
