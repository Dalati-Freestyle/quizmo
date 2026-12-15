/// Snapshots through the internet relay (#152): the host sends the shared
/// guest game once per broadcast, the relay joins it with every guest's own
/// part, and every device sees the same game as before.
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/backend/internet_server.dart';
import 'package:quizmo/backend/relay_host.dart';
import 'package:quizmo/backend/web_client_bundle.dart';
import 'package:quizmo/core/data/game_protocol_builder.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/quiz_client.dart';
import 'package:quizmo/core/protocol/messages.dart';
import 'package:web_socket_channel/io.dart';

void main() {
  const allowedOrigin = 'https://quiz.example.com';

  test('spliced frames are the frames', () {
    final message = GameSnapshotMessage(
      const GameState(),
      answers: const PlayerAnswers(),
      encodedGame: jsonEncode(const GameState().toJson()),
      roster: const RosterDelta(revision: 1),
    );
    final spliced = message.encodeSpliced()!;
    expect(spliced.joined, message.encode());
    expect(
      ServerMessage.decode(spliced.joined),
      isA<GameSnapshotMessage>().having((m) => m.roster, 'roster', isNotNull),
    );
    expect(GameSnapshotMessage(const GameState()).encodeSpliced(), isNull);
  });

  test('every guest of a relayed room sees the same game', () async {
    final server = InternetServer(
      publicOrigin: Uri.parse(allowedOrigin),
      webClient: InMemoryWebClientBundle({
        'index.html': Uint8List.fromList(utf8.encode('<html>quizmo</html>')),
      }),
    );
    final base = Uri.parse('http://127.0.0.1:${await server.start(port: 0)}');
    final engine = QuizEngineBloc(
      questionBank: const [
        TrueFalseQuestion(id: 'q', prompt: 'True?', correctAnswer: true),
      ],
    );
    final host = RelayHost(
      engine: engine,
      origin: base,
      connect: (uri) =>
          IOWebSocketChannel.connect(uri, headers: {'Origin': allowedOrigin}),
    );
    final clients = <QuizClient>[];
    addTearDown(() async {
      for (final client in clients) {
        await client.dispose();
      }
      await host.dispose();
      await engine.close();
      await server.close();
    });
    await host.start();
    final room = host.endpoint!.publicUri!;
    for (var i = 0; i < 4; i++) {
      final client = QuizClient(baseUri: room);
      clients.add(client);
      await client.connect(name: 'Player $i', handshakeProbes: 1);
    }
    final started = [
      for (final client in clients)
        client.games.firstWhere(
          (game) => game.round.question?.id == 'q' && game.players.length == 4,
        ),
    ];
    engine
      ..add(const StartGameEvent())
      ..add(const StartRoundEvent('q'));
    final games = await Future.wait(started)
        .timeout(const Duration(seconds: 10));
    final expected = guestSnapshotOf(engine.publishedGame, title: 'x');
    for (final game in games) {
      expect(game.players, expected.players);
      expect(game.round.question?.id, 'q');
    }
  });
}
