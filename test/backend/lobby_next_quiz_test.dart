/// One lobby, several quizzes (#141, #143): the hub hands its open
/// connections to the engine of the next quiz; players keep their identity,
/// TVs stay, and the overall standing goes on.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/backend/handlers/socket_handlers.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/protocol/messages.dart';

class _Peer {
  _Peer(SocketHub hub) {
    hub.attach(
      stream: input.stream,
      send: (frame) => messages.add(ServerMessage.decode(frame)),
      close: () async {},
    );
  }
  final input = StreamController<dynamic>();
  final messages = <ServerMessage>[];
  Future<void> send(ClientMessage message) async {
    input.add(message.encode());
    await pumpEventQueue();
  }

  String? get playerId =>
      messages.whereType<JoinAcceptedMessage>().lastOrNull?.playerId;
  GameState? get game =>
      messages.whereType<GameSnapshotMessage>().lastOrNull?.game;
}

const _first = TrueFalseQuestion(
  id: 'q1',
  prompt: 'Erstes Quiz?',
  correctAnswer: true,
);
const _second = TrueFalseQuestion(
  id: 'q2',
  prompt: 'Zweites Quiz?',
  correctAnswer: false,
);

void main() {
  test('players, TVs and the standing go over to the next quiz', () async {
    final first = QuizEngineBloc(questionBank: const [_first]);
    final hub = SocketHub(engine: first, serverName: 'Erstes');
    final tv = _Peer(hub);
    final ada = _Peer(hub);
    final bob = _Peer(hub);
    QuizEngineBloc? next;
    addTearDown(() async {
      for (final peer in [tv, ada, bob]) {
        await peer.input.close();
      }
      await hub.close();
      await next?.close();
    });
    await tv.send(const WatchRequest());
    await ada.send(const JoinRequest(name: 'Ada'));
    await bob.send(const JoinRequest(name: 'Bob'));
    final adaId = ada.playerId!;
    final bobId = bob.playerId!;

    // Ada wins the first quiz.
    first
      ..add(const StartGameEvent())
      ..add(
        CorrectScoreEvent(
          requestId: 'r1',
          playerId: adaId,
          delta: 300,
          reason: 'Sieg',
        ),
      )
      ..add(const FinishQuizEvent(early: true));
    await pumpEventQueue();
    expect(first.state.game.isFinished, isTrue);

    final carry = LobbyCarry.after(
      first.state.game,
      quizName: 'Erstes',
      resumeTokenHashes: first.resumeTokenHashes,
    );
    final engine = next = QuizEngineBloc(
      questionBank: const [_second],
      lobby: carry,
    );
    await hub.replaceEngine(engine, serverName: 'Zweites');
    await first.close();

    // Everybody is still there, with the same identity, in the next quiz.
    expect(engine.state.game.players.keys, unorderedEquals([adaId, bobId]));
    expect(engine.state.game.players[adaId]!.isConnected, isTrue);
    expect(engine.resumeTokenHashes.keys, containsAll([adaId, bobId]));
    for (final peer in [tv, ada, bob]) {
      expect(
        peer.messages.whereType<WelcomeMessage>().last.serverName,
        'Zweites',
      );
      expect(peer.game!.isFinished, isFalse);
      expect(peer.game!.totalQuestionCount, 1);
      // No media in this quiz: the offer of the last one is taken back.
      expect(
        peer.messages.whereType<MediaPreloadMessage>().last.manifest.items,
        isEmpty,
      );
      // The overall standing: Ada first (2 place points), Bob second (1).
      expect(peer.game!.lobbyTotals.games, ['Erstes']);
      expect(peer.game!.lobbyTotals.playerPoints, {adaId: 2, bobId: 1});
    }
    // The next game is played over the same sockets.
    engine
      ..add(const StartGameEvent())
      ..add(const StartRoundEvent('q2'));
    await pumpEventQueue();
    await bob.send(
      SubmissionMessage(
        TrueFalseAnswer(
          playerId: bobId,
          questionId: 'q2',
          clientTimestampMicros:
              engine.state.game.round.startedAtHostMicros! + 1,
          clockOffsetMicros: 0,
          value: false,
        ),
      ),
    );
    expect(engine.state.game.round.answers.keys, contains(bobId));
    expect(tv.game!.round.question?.id, 'q2');
  });

  test('an unfinished game does not count for the standing', () {
    final game = GameState(
      players: const {'a': Player(id: 'a', name: 'A')},
      lobbyTotals: const LobbyTotals(games: ['Alt'], playerPoints: {'a': 3}),
    );
    final carry = LobbyCarry.after(game, quizName: 'Abgebrochen');
    expect(carry.totals.games, ['Alt']);
    expect(carry.totals.playerPoints, {'a': 3});
  });

  test('teams go on in a team quiz and are dropped in a solo quiz', () {
    final game = GameState(
      mode: const TeamMode(),
      teams: const {'t': Team(id: 't', name: 'Rot')},
      players: const {'a': Player(id: 'a', name: 'A', teamId: 't')},
    );
    final carry = LobbyCarry.after(game, quizName: 'Q');
    final team = QuizEngineBloc(mode: const TeamMode(), lobby: carry);
    final solo = QuizEngineBloc(lobby: carry);
    addTearDown(team.close);
    addTearDown(solo.close);
    expect(team.state.game.teams.keys, ['t']);
    expect(team.state.game.players['a']!.teamId, 't');
    expect(solo.state.game.teams, isEmpty);
    expect(solo.state.game.players['a']!.teamId, isNull);
  });
}
