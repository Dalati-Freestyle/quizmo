@TestOn('vm')
/// The host of an internet game loses its connection and comes back into the
/// same room; players keep their link and their identity.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:quizmo/backend/internet_server.dart';
import 'package:quizmo/backend/relay_host.dart';
import 'package:quizmo/backend/web_client_bundle.dart';
import 'package:quizmo/core/data/sample_quiz.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/net/quiz_client.dart';
import 'package:quizmo/core/net/retry_backoff.dart';
import 'package:web_socket_channel/io.dart';

void main() {
  const origin = 'https://quiz.example.com';
  const patience = Duration(seconds: 10);
  late InternetServer server;
  late int port;
  late QuizEngineBloc engine;
  late RelayHost host;
  final hostSockets = <IOWebSocketChannel>[];
  final clients = <QuizClient>[];

  InternetServer relay() => InternetServer(
    publicOrigin: Uri.parse(origin),
    restartGrace: const Duration(minutes: 1),
    webClient: InMemoryWebClientBundle({
      'index.html': Uint8List.fromList(utf8.encode('<html>quizmo</html>')),
    }),
  );

  setUp(() async {
    server = relay();
    port = await server.start(port: 0);
    engine = QuizEngineBloc(
      questionBank: sampleQuestionBank,
      teams: sampleTeams,
    );
    host = RelayHost(
      engine: engine,
      origin: Uri.parse('http://127.0.0.1:$port'),
      backoff: RetryBackoff(
        base: const Duration(milliseconds: 40),
        max: const Duration(milliseconds: 200),
      ),
      connect: (uri) {
        final socket = IOWebSocketChannel.connect(
          uri,
          headers: {'Origin': origin},
        );
        hostSockets.add(socket);
        return socket;
      },
    );
    await host.start();
  });
  tearDown(() async {
    for (final client in clients) {
      await client.dispose();
    }
    clients.clear();
    hostSockets.clear();
    await host.dispose();
    await engine.close();
    await server.close();
  });

  Future<void> until(bool Function() condition) =>
      Stream<void>.periodic(const Duration(milliseconds: 10))
          .firstWhere((_) => condition())
          .timeout(patience);

  Future<QuizClient> join(String name, {String? id, String? token}) async {
    final client = QuizClient(baseUri: host.endpoint!.publicUri!);
    clients.add(client);
    await client.connect(
      name: name,
      resumePlayerId: id,
      resumeToken: token,
      handshakeProbes: 1,
    );
    return client;
  }

  Future<void> lostAndBack(Future<void> Function() lose) async {
    final link = host.endpoint!.publicUri!;
    final ada = await join('Ada');
    engine.add(const StartGameEvent());
    engine.add(const StartRoundEvent('q-capital'));
    await until(() => engine.state.game.round.question != null);

    final dropped = ada.statuses.firstWhere(
      (status) => status != QuizClientStatus.connected,
    );
    await lose();
    // The player's device keeps trying instead of giving up.
    expect(await dropped.timeout(patience), isNot(QuizClientStatus.closed));
    await until(() => engine.state.game.recoveryPaused);
    expect(host.isRunning, isTrue);
    await until(() => !host.isReconnecting);
    expect(host.endpoint!.publicUri, link);

    // The game waits for Ada and goes on by itself.
    expect(engine.state.game.recoveryPaused, isTrue);
    final back = await join('Ada', id: ada.playerId, token: ada.resumeToken);
    expect(back.playerId, ada.playerId);
    await until(() => !engine.state.game.recoveryPaused);
    expect(engine.state.game.round.question!.id, 'q-capital');
    back.submitChoice(questionId: 'q-capital', optionId: 'a');
    await until(() => engine.state.game.round.answers.isNotEmpty);
  }

  test('a lost host socket leads back into the same room', () async {
    await lostAndBack(() => hostSockets.last.sink.close());
    expect(server.roomCount, 1);
  });

  test('a restarted relay gives the room back to its host', () async {
    await lostAndBack(() async {
      await server.close();
      server = relay();
      await server.start(port: port);
    });
  });

  test('while the host is away the room is open but takes nobody', () async {
    final link = host.endpoint!.publicUri!;
    await server.close();
    await until(() => host.isReconnecting);
    server = relay();
    await server.start(port: port);
    await until(() => !host.isReconnecting);
    final status = await http.get(link.replace(path: '${link.path}/status'));
    expect(status.statusCode, 200);
    // Nobody played: the game does not wait.
    await until(() => !engine.state.game.recoveryPaused);
  });

  test('a game paused before the loss stays paused', () async {
    engine.add(const PauseForRecoveryEvent());
    await until(() => engine.state.game.recoveryPaused);
    await hostSockets.last.sink.close();
    await until(() => host.isReconnecting);
    await until(() => !host.isReconnecting);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(engine.state.game.recoveryPaused, isTrue);
  });

  test('a wrong key opens another room, never this one', () async {
    final link = host.endpoint!.publicUri!;
    final stranger = IOWebSocketChannel.connect(
      Uri.parse('ws://127.0.0.1:$port/relay/host'),
      headers: {'Origin': origin},
    );
    final rooms = <Map<String, dynamic>>[];
    stranger.stream.listen(
      (frame) => rooms.add(jsonDecode(frame as String) as Map<String, dynamic>),
    );
    // A guest knows the room id, not the key it follows from.
    stranger.sink.add(
      jsonEncode({'type': 'resume', 'key': link.pathSegments.last}),
    );
    await until(() => rooms.length == 2);
    expect(rooms.last['room'], isNot(link.pathSegments.last));
    expect(host.isReconnecting, isFalse);
    await stranger.sink.close();
  });

  test('stopping the host closes the room for good', () async {
    final link = host.endpoint!.publicUri!;
    await host.stop();
    await until(() => server.roomCount == 0);
    final returning = QuizClient(baseUri: link);
    clients.add(returning);
    await expectLater(
      returning.connect(name: 'Ada', handshakeProbes: 1),
      throwsA(anything),
    );
  });
}
