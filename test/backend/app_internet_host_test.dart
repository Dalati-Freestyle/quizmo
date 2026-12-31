@TestOn('vm')
/// An installed app hosts an internet game on a server behind a sign-in
/// (#229): a small proxy stands in for oauth2-proxy.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:quizmo/backend/app_sign_in_page.dart';
import 'package:quizmo/backend/internet_server.dart';
import 'package:quizmo/backend/web_client_bundle.dart';
import 'package:quizmo/core/data/sample_quiz.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/net/app_sign_in.dart';
import 'package:quizmo/core/net/lan_discovery.dart';
import 'package:quizmo/core/net/quiz_client.dart';
import 'package:quizmo/core/net/relay_access.dart';
import 'package:quizmo/presentation/quizmaster/host_server_cubit.dart';

import '../helpers/fake_lan_discovery.dart';

/// Lets only requests with the session in force through, like the
/// `forward_auth` of `deploy/Caddyfile.google-auth`.
final class _Proxy {
  _Proxy(this._server) {
    _server.listen((request) => unawaited(_handle(request)));
  }

  static Future<_Proxy> bind() async =>
      _Proxy(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;
  final _client = HttpClient();
  final _sockets = <WebSocket>[];
  final _cut = <WebSocket>{};
  late int upstream;
  String session = 'first';

  Uri get origin => Uri.parse('http://127.0.0.1:${_server.port}');

  Future<void> _handle(HttpRequest request) async {
    final cookie = request.headers.value('cookie') ?? '';
    if (request.uri.path != '/api/health' &&
        !cookie.contains('_oauth2_proxy=$session')) {
      request.response
        ..statusCode = 302
        ..headers.set('location', 'https://accounts.example/sign-in');
      await request.response.close();
      return;
    }
    if (WebSocketTransformer.isUpgradeRequest(request)) {
      final WebSocket up;
      try {
        up = await WebSocket.connect(
          'ws://127.0.0.1:$upstream${request.uri}',
          headers: {'Origin': ?request.headers.value('origin')},
        );
      } on Object {
        request.response.statusCode = 502;
        await request.response.close();
        return;
      }
      final down = await WebSocketTransformer.upgrade(request);
      _sockets.addAll([up, down]);
      var over = false;
      void end() {
        over = true;
        unawaited(up.close());
        unawaited(down.close());
      }

      void pass(WebSocket to, Object? frame) {
        if (!over && !_cut.contains(to)) to.add(frame);
      }

      down.listen((frame) => pass(up, frame), onDone: end);
      up.listen((frame) => pass(down, frame), onDone: end);
      return;
    }
    final forward = await _client.open(
      request.method,
      '127.0.0.1',
      upstream,
      '${request.uri}',
    );
    forward.headers.set('cookie', cookie);
    final answer = await forward.close();
    request.response.statusCode = answer.statusCode;
    if (answer.headers.contentType case final type?) {
      request.response.headers.contentType = type;
    }
    await answer.pipe(request.response);
  }

  Future<void> cutSockets() async {
    final open = [..._sockets];
    _sockets.clear();
    _cut.addAll(open);
    for (final socket in open) {
      await socket.close(4000);
    }
  }

  Future<void> close() async {
    await cutSockets();
    _client.close(force: true);
    await _server.close(force: true);
  }
}

void main() {
  late _Proxy proxy;
  late InternetServer server;
  late QuizEngineBloc engine;
  late HostServerCubit host;
  late FakeBackend discovery;
  RelayAccess? stored;
  final clients = <QuizClient>[];

  RelayAccess access(String session) => RelayAccess(
    origin: proxy.origin,
    signIn: SessionSignIn('_oauth2_proxy=$session'),
  );

  setUp(() async {
    proxy = await _Proxy.bind();
    server = InternetServer(
      publicOrigin: proxy.origin,
      webClient: InMemoryWebClientBundle({
        'index.html': Uint8List.fromList(utf8.encode('<html>quizmo</html>')),
      }),
    );
    proxy.upstream = await server.start(port: 0);
    engine = QuizEngineBloc(
      questionBank: sampleQuestionBank,
      teams: sampleTeams,
    );
    discovery = FakeBackend();
    host = HostServerCubit(
      engine: engine,
      discovery: LanDiscoveryCubit(backend: discovery),
      relayAccess: () async => stored,
    );
    stored = access('first');
  });
  tearDown(() async {
    for (final client in clients) {
      await client.dispose();
    }
    clients.clear();
    await host.close();
    await engine.close();
    await discovery.close();
    await server.close();
    await proxy.close();
  });

  Future<void> until(bool Function() done) async {
    final limit = DateTime.now().add(const Duration(seconds: 25));
    while (!done()) {
      if (DateTime.now().isAfter(limit)) fail('Waited too long');
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  test('the app opens a room behind the sign-in and players join it', () async {
    await host.start();
    expect(host.state.error, isNull);
    final link = host.state.endpoint!.publicUri!;
    expect(link.origin, proxy.origin.origin);
    expect(link.pathSegments.first, 'rooms');
    expect(host.state.port, isNot(proxy.origin.port));

    final player = QuizClient(baseUri: host.state.endpoint!.lanUri);
    clients.add(player);
    await player.connect(name: 'Ada', teamId: 'team-red', handshakeProbes: 1);
    await until(() => engine.state.game.connectedPlayers.length == 1);

    // Neither link nor log carries the sign-in.
    final visible = [
      '${host.state.endpoint!.lanUri}',
      '${host.state.endpoint!.lanTvUri}',
      for (final entry in host.state.logs) entry.message,
      jsonEncode(engine.state.game.redactedForPlayers().toJson()),
    ].join('\n');
    expect(visible, isNot(contains('_oauth2_proxy')));

    await host.stop();
    expect(RelaySignIns.headersFor(proxy.origin), isEmpty);
  });

  test(
    'without a sign-in the room does not open and the host is told',
    () async {
      stored = RelayAccess(origin: proxy.origin);
      await host.start();
      expect(host.state.status, HostServerStatus.failed);
      expect(host.state.signInNeeded, isTrue);
      expect(host.state.error, relayProbeMessage(RelayProbe.signInNeeded));

      stored = access('first');
      await host.start();
      expect(host.state.status, HostServerStatus.running);
      expect(host.state.signInNeeded, isFalse);
    },
  );

  test('a sign-in that ends is renewed and the room stays', () async {
    await host.start();
    final link = host.state.endpoint!.publicUri;
    proxy.session = 'second';
    await proxy.cutSockets();
    await until(() => host.state.reconnecting && host.state.signInNeeded);
    expect(host.state.status, HostServerStatus.running);

    stored = access('second');
    await until(() => !host.state.reconnecting);
    expect(host.state.signInNeeded, isFalse);
    expect(host.state.endpoint!.publicUri, link);
    expect(
      (await http.get(
        proxy.origin.resolve('${link!.path}/status'),
        headers: stored!.headers,
      )).statusCode,
      200,
    );
  }, timeout: const Timeout(Duration(minutes: 1)));

  test('without a server the app hosts in the local network', () async {
    stored = null;
    await host.start(port: 0);
    expect(host.state.status, HostServerStatus.running);
    expect(host.state.endpoint!.publicUri, isNull);
  });

  test('the page hands only the session over, sealed for the app', () async {
    final request = await AppSignInRequest.create(proxy.origin);
    const cookies =
        'theme=dark; _oauth2_proxy=first; other_oauth2_proxy=x; _oauth2_proxy_1=rest';
    Future<http.Response> page(Uri uri) =>
        http.get(uri, headers: {'cookie': cookies, 'accept-language': 'de-DE'});

    final app = await page(request.page());
    expect(app.statusCode, 200);
    expect(app.body, contains(request.code));
    expect(app.body, isNot(contains('first')));
    final data = RegExp(r'quizmo:(?:&#47;|/){2}signin\?data=([\w-]+)')
        .firstMatch(app.body)![1]!;
    expect(
      (await request.open(data)).cookie,
      '_oauth2_proxy=first; _oauth2_proxy_1=rest',
    );

    final desktop = await page(request.page(port: 45678));
    expect(desktop.body, contains('127.0.0.1:45678'));
    for (final bad in [
      proxy.origin.resolve('/relay/app-login'),
      proxy.origin.resolve('/relay/app-login?key=%3Cscript%3E'),
      proxy.origin.resolve('/relay/app-login?key=${request.appKey}&port=80'),
      proxy.origin.resolve(
        '/relay/app-login?key=${request.appKey}&port=1@evil.example',
      ),
    ]) {
      final answer = await page(bad);
      expect(answer.statusCode, 400, reason: '$bad');
      expect(answer.body, isNot(contains('<script>')));
    }
    expect(sessionCookiesOf('theme=dark; quizmo_access=k'), 'quizmo_access=k');
    expect(sessionCookiesOf(null), isEmpty);
  });
}
