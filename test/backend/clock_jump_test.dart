/// Clocks that are set or stand still during a game (#233), over a real
/// server and socket.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/backend/embedded_server.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/engine/scoring_rules.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/quiz_client.dart';
import 'package:quizmo/core/sync/clock.dart';

void main() {
  late QuizEngineBloc engine;
  late EmbeddedServer server;
  late Uri host;
  final clients = <QuizClient>[];

  Future<void> waitFor(bool Function(GameState) predicate) async {
    if (predicate(engine.state.game)) return;
    await engine.stream
        .firstWhere((s) => predicate(s.game))
        .timeout(const Duration(seconds: 5));
  }

  setUp(() async {
    engine = QuizEngineBloc(
      questionBank: const [
        BuzzerQuestion(
          id: 'q',
          prompt: '?',
          scoringRule: FixedPointsRule(correctPoints: 10),
        ),
      ],
    );
    server = EmbeddedServer(engine: engine);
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

  Future<QuizClient> join(
    String name, {
    NowMicros now = steadyNowMicros,
    NowMicros? wallClock,
  }) async {
    final client = QuizClient(baseUri: host, now: now, wallClock: wallClock);
    clients.add(client);
    await client.connect(name: name);
    await waitFor((g) => g.players.containsKey(client.playerId));
    return client;
  }

  Future<void> start() async {
    engine.add(const StartRoundEvent('q'));
    await waitFor((g) => g.round.status == RoundStatus.acceptingAnswers);
  }

  test('setting the clock of a device leaves its press where it was', () async {
    var set = 0;
    final jumping = await join('Ada', wallClock: () => systemNowMicros() + set);
    final other = await join('Ben');
    await start();
    set = 3600 * 1000000;
    final before = steadyNowMicros();
    jumping.pressBuzzer('q');
    await Future<void>.delayed(const Duration(milliseconds: 60));
    other.pressBuzzer('q');
    await waitFor((g) => g.round.buzzerQueue.length == 2);
    final queue = engine.state.game.round.buzzerQueue;
    expect(queue.first.playerId, jumping.playerId);
    expect((queue.first.hostTimestampMicros - before).abs(), lessThan(40000));
  });

  test('a press right after waking up waits for a fresh estimate', () async {
    // The steady clock of this device stands still while it sleeps.
    var slept = 0;
    final sleeper = await join(
      'Ada',
      now: () => steadyNowMicros() - slept,
      wallClock: steadyNowMicros,
    );
    await start();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    slept = 4000000;
    final before = steadyNowMicros();
    sleeper.pressBuzzer('q');
    await waitFor((g) => g.round.buzzerQueue.isNotEmpty);
    final press = engine.state.game.round.buzzerQueue.single;
    expect((press.hostTimestampMicros - before).abs(), lessThan(40000));
    expect(sleeper.clock.samples, hasLength(1));
  });

  test('the clock is measured in series, the room hears once', () async {
    final client = QuizClient(
      baseUri: host,
      resyncInterval: const Duration(milliseconds: 600),
    );
    clients.add(client);
    await client.connect(name: 'Ada', handshakeProbes: 1);
    var probes = 0;
    client.clockChanges.listen((_) => probes++);
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    expect(probes, QuizClient.probesPerSeries);
    expect(client.clock.samples, hasLength(1 + QuizClient.probesPerSeries));
  });
}
