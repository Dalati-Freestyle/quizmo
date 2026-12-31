/// Devices report ready over a real server and socket before a buzzer opens
/// (#231).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/backend/embedded_server.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/engine/scoring_rules.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/quiz_client.dart';
import 'package:quizmo/core/protocol/messages.dart';
import 'package:quizmo/core/sync/clock.dart';

void main() {
  test('measures the clock, reports ready and opens at one moment; an early '
      'press is refused', () async {
    final engine = QuizEngineBloc(
      questionBank: const [
        BuzzerQuestion(
          id: 'q',
          prompt: '?',
          scoringRule: FixedPointsRule(correctPoints: 10),
        ),
      ],
      buzzerLead: const Duration(milliseconds: 300),
    );
    final server = EmbeddedServer(engine: engine);
    final host = (await server.start(port: 0)).loopbackUri;
    final clients = [for (var i = 0; i < 2; i++) QuizClient(baseUri: host)];
    addTearDown(() async {
      for (final client in clients) {
        await client.dispose();
      }
      await server.dispose();
      await engine.close();
    });
    Future<GameState> waitFor(bool Function(GameState) test) async =>
        test(engine.state.game)
        ? engine.state.game
        : (await engine.stream
                  .firstWhere((s) => test(s.game))
                  .timeout(const Duration(seconds: 5)))
              .game;
    for (final (index, client) in clients.indexed) {
      await client.connect(name: 'P$index');
    }
    await waitFor((g) => g.players.length == 2);
    expect(engine.readyReporters, {for (final c in clients) c.playerId});

    final errors = <ProtocolErrorMessage>[];
    final subscription = clients.first.errors.listen(errors.add);
    addTearDown(subscription.cancel);
    final startedAt = steadyNowMicros();
    engine.add(const StartRoundEvent('q'));
    await waitFor((g) => g.round.release?.isWaiting ?? false);
    clients.first.pressBuzzer('q');
    final released = await waitFor(
      (g) => !(g.round.release?.isWaiting ?? true),
    );
    final release = released.round.release!;
    // Both reported, so nobody waited for the timeout.
    expect(release.missingPlayerIds, isEmpty);
    expect(
      release.opensAtMicros! - startedAt,
      lessThan(engine.buzzerReadyTimeout.inMicroseconds),
    );
    expect(released.round.buzzerQueue, isEmpty);

    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(errors.single.code, 'invalidTimestamp');
    clients.first.pressBuzzer('q');
    final pressed = await waitFor((g) => g.round.buzzerQueue.isNotEmpty);
    expect(pressed.round.fastestPress!.playerId, clients.first.playerId);
  });
}
