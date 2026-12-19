/// Smart home events from the TV view of the game (#111).
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/home_assistant.dart';

const kEpoch = 1700000000000000;

void main() {
  test(
    'a played question yields the room events, never the answer early',
    () async {
      final engine = QuizEngineBloc(
        questionBank: const [
          TrueFalseQuestion(id: 'q', prompt: 'Q?', correctAnswer: true),
        ],
        teams: const {'a': Team(id: 'a', name: 'Alpha')},
        mode: const TeamMode(),
        now: () => kEpoch,
      );
      addTearDown(engine.close);
      final events = <QuizmoEvent>[];
      var last = engine.state.game.redactedForPlayers();
      engine.stream.listen((state) {
        final guest = state.game.redactedForPlayers();
        events.addAll(quizmoEvents(last, guest));
        last = guest;
      });
      Future<void> send(QuizEngineEvent event) async {
        engine.add(event);
        await pumpEventQueue();
      }

      await send(const StartGameEvent());
      await send(
        const PlayerJoinedEvent(Player(id: 'p', name: 'P', teamId: 'a')),
      );
      await send(const StartRoundEvent('q'));
      await send(
        const SubmitAnswerEvent(
          TrueFalseAnswer(
            playerId: 'p',
            questionId: 'q',
            clientTimestampMicros: kEpoch,
            clockOffsetMicros: 0,
            value: true,
          ),
        ),
      );
      final beforeReveal = events.map((e) => e.type).toList();
      expect(
        beforeReveal,
        containsAllInOrder([
          'quizmo_game_started',
          'quizmo_question_started',
          'quizmo_answers_open',
        ]),
      );
      // Nothing tells that the team answered (or what) before the reveal.
      expect(events.any((e) => jsonEncode(e.data).contains('true')), isFalse);
      await send(const EndRoundEvent());
      final revealed = events.firstWhere((e) => e.type == 'quizmo_revealed');
      expect(revealed.data['result'], 'correct');
      await send(const FinishQuizEvent());
      final over = events.firstWhere((e) => e.type == 'quizmo_game_over');
      expect(over.data['team'], 'Alpha');
      expect(over.data['rgb'], hasLength(3));
    },
  );

  test('only a started quiz that did not end counts as aborted', () {
    final lobby = GameState.fromJson(const GameState().toJson());
    final running = lobby.copyWith(isStarted: true);
    final finished = running.copyWith(isFinished: true);
    expect(quizmoEvents(running, lobby), contains(quizmoAborted));
    expect(quizmoEvents(finished, lobby), isNot(contains(quizmoAborted)));
    expect(quizmoEvents(lobby, lobby), isEmpty);
    expect(quizmoGameLeft(finished), isFalse);
  });

  test('time marks and the final countdown', () {
    expect(quizmoTimeEvent(20).type, 'quizmo_time_remaining');
    expect(quizmoTimeEvent(10).type, 'quizmo_final_countdown');
  });

  test(
    'events go to the REST API with the token, failures are reported',
    () async {
      final requests = <http.Request>[];
      final errors = <String>[];
      final sender = HomeAssistantSender(
        HomeAssistantConfig(
          baseUri: Uri.parse('http://ha.local:8123'),
          token: 'secret',
        ),
        gap: Duration.zero,
        onError: errors.add,
        client: MockClient((request) async {
          requests.add(request);
          return http.Response(
            '',
            request.url.path.endsWith('bad') ? 500 : 200,
          );
        }),
      );
      sender.send(const QuizmoEvent('quizmo_hint', {'number': 1}));
      sender.send(const QuizmoEvent('quizmo_bad'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(requests.first.url.path, '/api/events/quizmo_hint');
      expect(requests.first.headers['authorization'], 'Bearer secret');
      expect(jsonDecode(requests.first.body), {'number': 1});
      expect(errors.single, contains('500'));
      expect(await sender.test(const QuizmoEvent('quizmo_test')), isNull);
      sender.close();
      expect(HomeAssistantConfig(baseUri: Uri(), token: '').isUsable, isFalse);
    },
  );
}
