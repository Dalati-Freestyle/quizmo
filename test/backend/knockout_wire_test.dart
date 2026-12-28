/// A knock-out reaches players, TVs and the saved game also after the first
/// question was settled (its rounds are numbers, not objects).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/backend/handlers/socket_handlers.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/protocol/messages.dart';

void main() {
  test('guests can read the lives after a settled question', () async {
    final engine = QuizEngineBloc(
      questionBank: const [
        TrueFalseQuestion(id: 'q', prompt: 'True?', correctAnswer: true),
      ],
      knockoutLives: 2,
    );
    final hub = SocketHub(engine: engine, serverName: 'Test');
    final input = StreamController<dynamic>();
    final frames = <String>[];
    hub.attach(
      stream: input.stream,
      send: frames.add,
      close: () async => input.close(),
    );
    addTearDown(() async {
      await hub.close();
      await engine.close();
    });
    Future<void> settle() async {
      await pumpEventQueue();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      await pumpEventQueue();
    }

    input.add(const JoinRequest(name: 'Ada').encode());
    await settle();
    engine
      ..add(const StartGameEvent())
      ..add(const StartRoundEvent('q'))
      ..add(const RevealRoundEvent());
    await settle();
    final knockout = engine.state.game.knockout!;
    expect(knockout.settledRounds, hasLength(1));

    final snapshots = [
      for (final frame in frames)
        if (ServerMessage.decode(frame) case final GameSnapshotMessage s) s,
    ];
    expect(snapshots.last.game.knockout, knockout);
    expect(
      KnockoutState.fromJson(
        jsonDecode(jsonEncode(knockout.toJson())) as Map<String, Object?>,
      ),
      knockout,
    );
  });
}
