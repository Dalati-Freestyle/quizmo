/// A broadcast that leaves while somebody joins must not take the newcomer
/// for a player the host removed.
@TestOn('vm')
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/backend/embedded_server.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/net/quiz_client.dart';

/// Takes players in late, so a broadcast surely falls into the gap.
class _SlowEngine extends QuizEngineBloc {
  _SlowEngine() : super(questionBank: const []);

  bool slow = false;

  @override
  void add(QuizEngineEvent event) {
    if (slow && event is PlayerJoinedEvent) {
      super.add(const SetTvSoundsEvent(false));
      Timer(const Duration(milliseconds: 300), () => super.add(event));
    } else {
      super.add(event);
    }
  }
}

void main() {
  test('a join in the middle of a broadcast is not a removal', () async {
    final engine = _SlowEngine();
    final server = EmbeddedServer(engine: engine);
    final base = Uri.parse(
      'http://127.0.0.1:${(await server.start(port: 0)).port}',
    );
    final first = QuizClient(baseUri: base);
    final second = QuizClient(baseUri: base);
    addTearDown(() async {
      await first.dispose();
      await second.dispose();
      await server.stop();
      await engine.close();
    });
    await first.connect(name: 'Anna', handshakeProbes: 1);
    engine.slow = true;
    await second.connect(name: 'Ben', handshakeProbes: 1, joinAttempts: 1);
    expect(engine.state.game.players, hasLength(2));
    // A real removal is still told.
    final removed = second.errors.firstWhere((e) => e.code == 'kicked');
    engine.add(KickPlayerEvent(second.playerId!));
    await removed.timeout(const Duration(seconds: 5));
  });
}
