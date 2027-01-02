/// The whole way of an encrypted room (#228): the host's switch, a player who
/// enters the room code, a TV that is let in, and the end of the room.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/backend/internet_server.dart';
import 'package:quizmo/backend/web_client_bundle.dart';
import 'package:quizmo/core/crypto/session_code.dart';
import 'package:quizmo/core/data/sample_quiz.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/net/lan_discovery.dart';
import 'package:quizmo/core/net/quiz_client.dart';
import 'package:quizmo/core/net/relay_access.dart';
import 'package:quizmo/core/net/room_keys.dart';
import 'package:quizmo/core/net/screen_handover.dart';
import 'package:quizmo/core/net/session_uri.dart';
import 'package:quizmo/presentation/quizmaster/host_server_cubit.dart';
import 'package:quizmo/presentation/room_code/room_code_card.dart';
import 'package:quizmo/presentation/spectator/spectator_session_cubit.dart';

import '../helpers/fake_lan_discovery.dart';

void main() {
  late InternetServer server;
  late QuizEngineBloc engine;
  late HostServerCubit host;
  late FakeBackend discovery;
  late Uri base;
  var encrypt = true;
  RelayAccess? relay;

  setUp(() async {
    RoomKeys.reset();
    // The relay only takes hosts of its own origin, so the port is known first.
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = probe.port;
    await probe.close();
    base = Uri.parse('http://127.0.0.1:$port');
    server = InternetServer(
      publicOrigin: base,
      webClient: InMemoryWebClientBundle({
        'index.html': Uint8List.fromList(utf8.encode('<html>quizmo</html>')),
      }),
    );
    await server.start(port: port);
    relay = RelayAccess(origin: base);
    engine = QuizEngineBloc(
      questionBank: sampleQuestionBank,
      teams: sampleTeams,
    );
    discovery = FakeBackend();
    host = HostServerCubit(
      engine: engine,
      discovery: LanDiscoveryCubit(backend: discovery),
      relayAccess: () async => relay,
      encryptRoom: () async => encrypt,
    );
  });
  tearDown(() async {
    await host.close();
    await engine.close();
    await discovery.close();
    await server.close();
    RoomKeys.reset();
  });

  Future<void> until(bool Function() done) async {
    final limit = DateTime.now().add(const Duration(seconds: 15));
    while (!done()) {
      if (DateTime.now().isAfter(limit)) fail('Waited too long');
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  test('a TV without the key asks for it and shows the game after', () async {
    encrypt = true;
    await host.start();
    expect(host.state.error, isNull);
    final room = host.state.endpoint!.publicUri!;
    expect(saysSealed(room), isTrue);
    final key = RoomKeys.of(room)!;
    // The device of the TV has no key.
    RoomKeys.use(room, null);

    final tv = SpectatorSessionCubit(baseUri: room);
    addTearDown(tv.close);
    unawaited(tv.start());
    await until(() => tv.state.needsRoomCode);
    expect(tv.state.game, isNull);

    final code = ScreenCode.random(
      server: Uri.parse(room.origin),
      room: room.pathSegments[1],
    );
    final waiter = ScreenWaiter(
      code,
      onKey: (key) async {
        await RoomKeys.keep(room, key);
        await tv.reconnect();
      },
    );
    addTearDown(waiter.close);
    while (await sendKeyToScreen(code, key) != ScreenSendResult.sent) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    await until(() => tv.state.isConnected && tv.state.game != null);
    expect(tv.state.needsRoomCode, isFalse);
  });

  test('the room code alone lets a guest in, without the link', () async {
    encrypt = true;
    await host.start();
    final shown = roomCodeOf(host.state.endpoint!.publicUri)!;
    final code = SessionCode.tryParse(shown.text)! as RoomCode;
    // What `enterRoomCode` makes of it on a device that knows nothing else.
    final address = code.server.replace(
      path: '/rooms/${code.room}',
      queryParameters: {kSealedParameter: '1'},
    );
    await RoomKeys.keep(address, code.key);
    final guest = QuizClient(baseUri: address);
    addTearDown(guest.dispose);
    await guest.connect(name: 'Ada', handshakeProbes: 1);
    await until(
      () => engine.state.game.players.values.any((p) => p.name == 'Ada'),
    );
  });

  test('the next room does not show its code on the TV by itself', () async {
    encrypt = true;
    await host.start();
    engine.add(const SetTvRoomCodeEvent(true));
    await until(() => engine.state.game.tvRoomCode);
    // TVs hear of it, and nobody hears the key.
    expect(engine.publishedGame.tvRoomCode, isTrue);
    final key = RoomKeys.of(host.state.endpoint!.publicUri!)!;
    expect(
      jsonEncode(engine.publishedGame.toJson()),
      isNot(contains(base64UrlEncode(key).replaceAll('=', ''))),
    );
    await host.stop();
    await host.start();
    await until(() => !engine.state.game.tvRoomCode);
  });

  test('the host forgets the key with the room', () async {
    encrypt = true;
    await host.start();
    final room = host.state.endpoint!.publicUri!;
    expect(RoomKeys.of(room), hasLength(32));
    // Neither link nor log carries it.
    final key = RoomKeys.of(room)!;
    final visible = [
      '$room',
      for (final entry in host.state.logs) entry.message,
    ].join('\n');
    for (final form in [base64Encode(key), base64UrlEncode(key)]) {
      expect(visible, isNot(contains(form.replaceAll('=', ''))));
    }
    await host.stop();
    expect(RoomKeys.of(room), isNull);
  });

  test('switched off and in the local network nothing is encrypted', () async {
    encrypt = false;
    await host.start();
    expect(saysSealed(host.state.endpoint!.publicUri!), isFalse);
    expect(RoomKeys.of(host.state.endpoint!.publicUri!), isNull);
    await host.stop();
    encrypt = true;
    relay = null;
    await host.start(port: 0);
    expect(host.state.endpoint!.publicUri, isNull);
    expect(RoomKeys.of(host.state.endpoint!.lanUri), isNull);
  });
}
