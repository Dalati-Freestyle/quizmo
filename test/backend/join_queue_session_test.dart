/// A player who waits in the host's join line (#152) sees the place instead
/// of an error, and the notice goes away once the player is in.
@TestOn('vm')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/backend/embedded_server.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/net/quiz_client.dart';
import 'package:quizmo/core/protocol/messages.dart';
import 'package:quizmo/presentation/player/player_session_cubit.dart';
import 'package:quizmo/presentation/player/player_session_store.dart';

class _MemoryStore extends PlayerSessionStore {
  SavedPlayerSession? session;
  @override
  Future<SavedPlayerSession?> read() async => session;
  @override
  Future<void> save(SavedPlayerSession value) async => session = value;
  @override
  Future<void> clear() async => session = null;
}

void main() {
  test(
    'the session shows the place in the line while the host is busy',
    () async {
      final engine = QuizEngineBloc();
      // A host whose storage takes a moment: the join ahead holds the line.
      engine.persistRecovery = () =>
          Future<void>.delayed(const Duration(milliseconds: 1500));
      final server = EmbeddedServer(engine: engine);
      final host = (await server.start(port: 0)).loopbackUri;
      final ahead = QuizClient(baseUri: host);
      final session = PlayerSessionCubit(store: _MemoryStore());
      addTearDown(() async {
        await session.close();
        await ahead.dispose();
        await server.dispose();
        await engine.close();
      });

      final first = ahead.connect(name: 'Ada', handshakeProbes: 1);
      await engine.stream
          .firstWhere((s) => s.game.players.isNotEmpty)
          .timeout(const Duration(seconds: 10));

      final places = <JoinQueuedMessage?>[];
      final statuses = <QuizClientStatus>[];
      final watching = session.stream.listen((state) {
        if (places.isEmpty || places.last != state.joinQueue) {
          places.add(state.joinQueue);
        }
        statuses.add(state.status);
      });
      await session.connect(baseUri: host, name: 'Bob');
      await first;
      await pumpEventQueue();
      await watching.cancel();

      final shown = places.whereType<JoinQueuedMessage>().toList();
      expect(shown, isNotEmpty);
      expect(shown.first.position, greaterThanOrEqualTo(1));
      // In: the notice is gone.
      expect(session.state.joinQueue, isNull);
      expect(session.state.status, QuizClientStatus.connected);
      expect(statuses, isNot(contains(QuizClientStatus.failed)));
      expect(engine.state.game.players.length, 2);
    },
  );
}
