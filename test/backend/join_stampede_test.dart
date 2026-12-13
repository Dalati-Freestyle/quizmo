/// A small fixed step of the load test for CI (#152): real server, real
/// clients, everybody joins at the same moment. It checks what must hold on
/// every machine (nobody is turned away, nobody needs a second attempt, the
/// buzzer order follows the calculated host timestamps); the timings belong
/// to `tool/bench/load_test.dart` and `docs/performance.md`, because a CI
/// machine is no measuring device.
@TestOn('vm')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/backend/embedded_server.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/models/room_limits.dart';
import 'package:quizmo/core/net/quiz_client.dart';
import 'package:quizmo/core/net/retry_backoff.dart';
import 'package:quizmo/core/protocol/messages.dart';

void main() {
  late QuizEngineBloc engine;
  late EmbeddedServer server;
  late Uri host;
  final clients = <QuizClient>[];

  setUp(() async {
    engine = QuizEngineBloc(
      questionBank: const [
        BuzzerQuestion(id: 'buzz', prompt: 'Buzzer', hostEndsRound: true),
      ],
      autoContinueBuzzer: false,
    );
    server = EmbeddedServer(
      engine: engine,
      limits: const RoomLimits(devices: 64, reservedScreens: 4),
    );
    host = (await server.start(port: 0)).loopbackUri;
  });
  tearDown(() async {
    for (final client in clients) {
      await client.dispose();
    }
    clients.clear();
    await server.dispose();
    await engine.close();
  });

  QuizClient client() {
    final value = QuizClient(baseUri: host);
    clients.add(value);
    return value;
  }

  test(
    '60 devices join at the same moment: nobody is turned away, and the '
    'buzzer order follows the host timestamps, not the arrival',
    () async {
      const count = 60;
      final crowd = [for (var i = 0; i < count; i++) client()];
      final queued = <int>{};
      for (var i = 0; i < count; i++) {
        crowd[i].joinQueue.listen((place) {
          if (place != null) queued.add(i);
        });
      }
      await Future.wait([
        for (var i = 0; i < count; i++)
          crowd[i].connect(
            name: 'P${i.toString().padLeft(2, '0')}',
            handshakeProbes: 2,
          ),
      ]);

      expect(crowd.every((c) => c.playerId != null), isTrue);
      // No timeout, no second attempt: the line answered everybody.
      expect(crowd.every((c) => c.joinAttempts == 1), isTrue);
      expect(engine.state.game.players.length, count);
      expect(server.connectionCount, count);

      // The 61st player meets the limit (60 player places of 64 devices) …
      final beyond = client();
      await expectLater(
        beyond.connect(name: 'Zu viel', handshakeProbes: 1),
        throwsA(
          isA<JoinRejectedException>().having((e) => e.code, 'code', 'roomFull'),
        ),
      );
      // … a refusal is final, never retried.
      expect(beyond.joinAttempts, 1);
      // … while a TV still finds one of the kept places.
      final tv = client();
      await tv.watch();
      expect(tv.status, QuizClientStatus.connected);

      // Rule 3: the presses are sent in index order, but stamped in the
      // opposite order. The queue must follow the stamps.
      engine
        ..add(const StartGameEvent())
        ..add(const StartRoundEvent('buzz'));
      await engine.stream
          .firstWhere((s) => s.game.round.status.acceptsInput)
          .timeout(const Duration(seconds: 10));
      await Future<void>.delayed(const Duration(milliseconds: 150));
      final latest = DateTime.now().microsecondsSinceEpoch;
      for (var i = 0; i < count; i++) {
        crowd[i].submitAnswer(
          (playerId, _, offset) => BuzzerPress(
            playerId: playerId,
            questionId: 'buzz',
            // Host instant `latest - i ms`: whoever sends later pressed
            // earlier.
            clientTimestampMicros: latest - i * 1000 + offset,
            clockOffsetMicros: offset,
          ),
        );
      }
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      while (engine.state.game.round.buzzerQueue.length < count &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      final queue = engine.state.game.round.buzzerQueue;
      expect(queue.length, count);
      final stamps = [for (final press in queue) press.hostTimestampMicros];
      expect(stamps, [...stamps]..sort());
      expect(
        [for (final press in queue) engine.state.game.players[press.playerId]!.name],
        [
          for (var i = count - 1; i >= 0; i--)
            'P${i.toString().padLeft(2, '0')}',
        ],
      );
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test('a host that answers only on the second attempt is joined after a '
      'pause, without an error', () async {
    // Nobody listens on the port during the first attempt.
    final port = server.endpoint!.port;
    await server.stop();
    final late = QuizClient(
      baseUri: Uri.parse('http://127.0.0.1:$port'),
      backoff: RetryBackoff(
        base: const Duration(milliseconds: 600),
        max: const Duration(milliseconds: 600),
      ),
    );
    clients.add(late);
    final statuses = <QuizClientStatus>[];
    late.statuses.listen(statuses.add);
    final joining = late.connect(name: 'Ada', handshakeProbes: 1);
    // The first attempt has failed (how long a refused connection takes
    // depends on the system): the host comes up during the pause.
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    while (late.lastError == null && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await server.start(port: port);
    await joining;

    expect(late.playerId, isNotNull);
    expect(late.joinAttempts, greaterThan(1));
    // Between the attempts the device stays "connecting": no failure and no
    // disconnect that a screen would show.
    expect(statuses, isNot(contains(QuizClientStatus.failed)));
    expect(late.status, QuizClientStatus.connected);
  });

  test('a host that never answers is reported after the last attempt', () async {
    final port = server.endpoint!.port;
    await server.stop();
    final lost = QuizClient(
      baseUri: Uri.parse('http://127.0.0.1:$port'),
      backoff: RetryBackoff(
        base: const Duration(milliseconds: 20),
        max: const Duration(milliseconds: 20),
      ),
    );
    clients.add(lost);
    await expectLater(
      lost.connect(name: 'Ada', handshakeProbes: 1, joinAttempts: 2),
      throwsA(anything),
    );
    expect(lost.joinAttempts, 2);
    expect(lost.status, QuizClientStatus.failed);
  });

  test('an old client simply ignores the place in the line', () {
    // Clients before 1.9.0 drop every server message they do not know
    // (`QuizClient._onFrame` catches the decoding error): this is what such
    // a client does with the new message.
    final frame = const JoinQueuedMessage(position: 7, waitMillis: 1200)
        .encode();
    expect(frame, contains('"type":"joinQueued"'));
    final decoded = ServerMessage.decode(frame) as JoinQueuedMessage;
    expect(decoded.position, 7);
    expect(decoded.waitMillis, 1200);
    expect(
      (ServerMessage.decode('{"type":"joinQueued","position":3}')
              as JoinQueuedMessage)
          .waitMillis,
      isNull,
    );
    expect(
      () => ServerMessage.decode('{"type":"somethingNewer"}'),
      throwsA(isA<JsonContractException>()),
    );
  });
}
