/// The app opens with the last session; while its host stays away the player
/// must still be able to join another game.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/backend/embedded_server.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/quiz_client.dart';
import 'package:quizmo/presentation/player/player_session_cubit.dart';
import 'package:quizmo/presentation/player/player_session_store.dart';

class _Store extends PlayerSessionStore {
  _Store(this.session);
  SavedPlayerSession? session;
  @override
  Future<SavedPlayerSession?> read() async => session;
  @override
  Future<void> save(SavedPlayerSession value) async => session = value;
  @override
  Future<void> clear() async => session = null;
}

void main() {
  test('a running search for the last host does not disturb joining '
      'another one', () async {
    // Takes connections and never answers, like a host behind a firewall.
    final silent = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final sockets = <Socket>[];
    silent.listen(sockets.add);
    final engine = QuizEngineBloc(
      questionBank: const [
        TrueFalseQuestion(id: 'q', prompt: '?', correctAnswer: true),
      ],
      teams: const {'a': Team(id: 'a', name: 'A')},
    );
    final server = EmbeddedServer(engine: engine);
    final host = (await server.start(port: 0)).loopbackUri;
    final cubit = PlayerSessionCubit(
      store: _Store(
        SavedPlayerSession(
          host: Uri.parse('http://127.0.0.1:${silent.port}'),
          name: 'Ada',
          playerId: 'old',
          token: 'old',
        ),
      ),
    );
    addTearDown(() async {
      await cubit.close();
      for (final socket in sockets) {
        socket.destroy();
      }
      await silent.close();
      await server.dispose();
      await engine.close();
    });

    final search = cubit.restore();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    // Not "connecting", which locks the join form.
    expect(cubit.state.status, QuizClientStatus.reconnecting);

    await cubit.connect(baseUri: host, name: 'Ada', lobbyOnly: true);
    await search;
    await Future<void>.delayed(const Duration(seconds: 3));
    expect(cubit.hostUri, host);
    expect(cubit.state.status, QuizClientStatus.connected);
    expect(cubit.state.isChoosingTeam, isTrue);
    expect(cubit.state.error, isNull);

    await cubit.joinTeam(teamId: 'a');
    await pumpEventQueue();
    expect(cubit.state.playerId, isNotNull);
  });
}
