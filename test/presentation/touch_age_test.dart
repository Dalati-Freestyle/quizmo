/// A touch the browser handed over late counts from when it happened.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/player/player_session_cubit.dart';

void main() {
  const now = 10000000;
  late List<QuizEngineEvent> sent;

  PlayerSessionCubit cubit(RoundState round, {required int age}) {
    sent = [];
    final cubit = PlayerSessionCubit.local(
      playerId: 'p',
      initialGame: GameState(
        isStarted: true,
        players: const {'p': Player(id: 'p', name: 'Ada')},
        round: round,
      ),
      snapshots: const Stream.empty(),
      send: sent.add,
      now: () => now,
      touchAgeMicros: () => age,
    );
    addTearDown(cubit.close);
    return cubit;
  }

  RoundState buzzer({int opensAt = 0, Duration limit = Duration.zero}) =>
      RoundState(
        question: BuzzerQuestion(id: 'b', prompt: '?', timeLimit: limit),
        status: RoundStatus.acceptingAnswers,
        startedAtHostMicros: 0,
        release: BuzzerRelease(run: 1, opensAtMicros: opensAt),
      );

  test('the press is stamped with the touch, not with its arrival', () {
    cubit(buzzer(), age: 150000).buzz();
    final press = (sent.single as BuzzerPressEvent).press;
    expect(press.hostTimestampMicros, now - 150000);
  });

  test('a touch before the release stays too early', () {
    cubit(buzzer(opensAt: now - 100000), age: 150000).buzz();
    expect(sent, isEmpty);
    cubit(buzzer(opensAt: now - 200000), age: 150000).buzz();
    expect(sent, hasLength(1));
  });

  test('a touch just before the end still counts', () {
    final round = buzzer(limit: const Duration(microseconds: now - 100000));
    cubit(round, age: 0).buzz();
    expect(sent, isEmpty);
    cubit(round, age: 150000).buzz();
    expect(sent, hasLength(1));
  });

  test('a duel uses the touch as well', () {
    final round = buzzer().copyWith(
      status: RoundStatus.locked,
      duel: const BuzzerDuel(
        playerIds: ['p', 'q'],
        signal: WarmupState(run: 1, signalAtMicros: now - 400000),
      ),
    );
    cubit(round, age: 150000).buzz();
    expect((sent.single as DuelPressEvent).hostTimestampMicros, now - 150000);
  });
}
