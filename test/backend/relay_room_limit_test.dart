/// The room limit of the internet relay (#152): `QUIZMO_MAX_ROOM_DEVICES`,
/// told to the host, and a full room that says so.
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/backend/internet_server.dart';
import 'package:quizmo/backend/relay_host.dart';
import 'package:quizmo/backend/web_client_bundle.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/room_limits.dart';
import 'package:quizmo/core/net/quiz_client.dart';
import 'package:web_socket_channel/io.dart';

void main() {
  const allowedOrigin = 'https://quiz.example.com';
  InternetServer? server;
  late Uri base;
  final hosts = <RelayHost>[];
  final engines = <QuizEngineBloc>[];
  final clients = <QuizClient>[];

  Future<void> relay({int? maxGuests}) async {
    final bundle = InMemoryWebClientBundle({
      'index.html': Uint8List.fromList(utf8.encode('<html>quizmo</html>')),
    });
    server = maxGuests == null
        ? InternetServer(
            publicOrigin: Uri.parse(allowedOrigin),
            webClient: bundle,
          )
        : InternetServer(
            publicOrigin: Uri.parse(allowedOrigin),
            webClient: bundle,
            maxGuests: maxGuests,
          );
    base = Uri.parse('http://127.0.0.1:${await server!.start(port: 0)}');
  }

  Future<RelayHost> host({RoomLimits limits = const RoomLimits()}) async {
    final engine = QuizEngineBloc();
    engines.add(engine);
    final host = RelayHost(
      engine: engine,
      origin: base,
      limits: limits,
      connect: (uri) =>
          IOWebSocketChannel.connect(uri, headers: {'Origin': allowedOrigin}),
    );
    hosts.add(host);
    await host.start();
    return host;
  }

  QuizClient client(Uri room) {
    final client = QuizClient(baseUri: room);
    clients.add(client);
    return client;
  }

  tearDown(() async {
    for (final client in clients) {
      await client.dispose();
    }
    for (final host in hosts) {
      await host.dispose();
    }
    for (final engine in engines) {
      await engine.close();
    }
    await server?.close();
    server = null;
    clients.clear();
    hosts.clear();
    engines.clear();
  });

  test('QUIZMO_MAX_ROOM_DEVICES: unset is 128, a typo stops the start', () {
    expect(InternetServer.maxGuestsFrom(null), 128);
    expect(InternetServer.maxGuestsFrom(''), 128);
    expect(InternetServer.maxGuestsFrom('  '), 128);
    expect(InternetServer.maxGuestsFrom('300'), 300);
    expect(InternetServer.maxGuestsFrom(' 64 '), 64);
    for (final bad in ['abc', '0', '1', '-5', '12.5', '100000']) {
      expect(
        () => InternetServer.maxGuestsFrom(bad),
        throwsA(
          isA<ArgumentError>().having(
            (e) => '${e.message}',
            'message',
            contains('QUIZMO_MAX_ROOM_DEVICES'),
          ),
        ),
        reason: bad,
      );
    }
  });

  test('the flood guards grow with the room', () async {
    await relay();
    // The default room keeps the guards it always had.
    expect(server!.guestUpgradesPerMinute, 300);
    expect(server!.hostFramesPerSecond, 4096);
    await server!.close();
    await relay(maxGuests: 400);
    expect(server!.guestUpgradesPerMinute, 937);
    expect(server!.hostFramesPerSecond, 12800);
  });

  test('the host never promises more places than the relay serves', () async {
    await relay(maxGuests: 4);
    final small = await host(
      limits: const RoomLimits(devices: 300, reservedScreens: 8),
    );
    expect(small.relayDevices, 4);
    expect(small.limits.devices, 4);
    expect(small.limits.players, 4);
    // A host that wants less keeps its own limit.
    final smaller = await host(
      limits: const RoomLimits(devices: 3, reservedScreens: 1),
    );
    expect(smaller.limits, const RoomLimits(devices: 3, reservedScreens: 1));
  });

  test(
    'a device beyond the limit reads "room full", not "unreachable"',
    () async {
      await relay(maxGuests: 3);
      final room = (await host()).endpoint!.publicUri!;
      for (var i = 0; i < 3; i++) {
        await client(room).connect(name: 'Player $i', handshakeProbes: 1);
      }
      final beyond = client(room);
      await expectLater(
        beyond.connect(name: 'Zu viel', handshakeProbes: 1),
        throwsA(
          isA<JoinRejectedException>()
              .having((e) => e.code, 'code', 'roomFull')
              .having((e) => e.message, 'message', contains('höchstens 3')),
        ),
      );
      expect(beyond.joinAttempts, 1);
    },
  );
}
