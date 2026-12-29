/// Presses of the same moment are decided by a duel (#234).
library;

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/engine/scoring_rules.dart';
import 'package:quizmo/core/models/models.dart';

import '../../support/manual_timers.dart';

const _question = BuzzerQuestion(
  id: 'q',
  prompt: 'Buzz',
  timeLimit: Duration(seconds: 10),
  scoringRule: FixedPointsRule(correctPoints: 10),
);

void main() {
  late QuizEngineBloc engine;
  late ManualTimers timers;

  Future<void> send(QuizEngineEvent event) async {
    engine.add(event);
    await pumpEventQueue();
  }

  Future<void> advance(int micros) async {
    timers.advance(Duration(microseconds: micros));
    await pumpEventQueue();
  }

  RoundState round() => engine.state.game.round;
  BuzzerDuel duel() => round().duel!;
  List<String> queue() => [for (final p in round().buzzerQueue) p.playerId];

  void create({GameState? restored, Map<String, String> teams = const {}}) {
    engine = QuizEngineBloc(
      questionBank: const [_question],
      teams: {for (final id in teams.values) id: Team(id: id, name: id)},
      mode: teams.isEmpty ? const SoloMode() : const TeamMode(),
      autoContinueBuzzer: false,
      duelWithin: QuizEngineBloc.defaultDuelWithin,
      random: Random(1),
      now: () => timers.nowMicros,
      createTimer: timers.create,
      restoredGame: restored,
    );
    addTearDown(engine.close);
  }

  /// Everybody in [presses] buzzes, that many microseconds after the start,
  /// in this order of arrival; then the grace window ends.
  Future<void> play(
    Map<String, int> presses, {
    Map<String, String> teams = const {},
  }) async {
    timers = ManualTimers()..nowMicros = 1000000;
    create(teams: teams);
    for (final id in presses.keys) {
      await send(
        PlayerJoinedEvent(Player(id: id, name: id, teamId: teams[id])),
      );
    }
    await send(const StartRoundEvent('q'));
    final start = timers.nowMicros;
    await advance(2000000);
    for (final MapEntry(key: id, value: at) in presses.entries) {
      await send(
        BuzzerPressEvent(
          BuzzerPress(
            playerId: id,
            questionId: 'q',
            clientTimestampMicros: start + at,
            clockOffsetMicros: 0,
          ),
        ),
      );
    }
    await advance(350000);
  }

  Future<void> press(String id, int reaction, {int? signal}) => send(
    DuelPressEvent(
      playerId: id,
      signalAtMicros: signal ?? duel().signal.signalAtMicros,
      hostTimestampMicros: duel().signal.signalAtMicros + reaction,
    ),
  );

  Future<void> toSignal([int after = 900000]) =>
      advance(duel().signal.signalAtMicros + after - timers.nowMicros);

  test('a clear order needs no duel', () async {
    await play({'a': 1001000, 'b': 1000000});
    expect(round().duel, isNull);
    expect(round().activePlayerId, 'b');
  });

  test('the winner of the duel has the floor, whoever arrived first', () async {
    await play({'a': 1000000, 'b': 1000400, 'c': 1500000});
    expect(duel().playerIds, ['a', 'b']);
    expect(duel().isRunning, isTrue);
    expect(round().status, RoundStatus.locked);
    expect(round().activePlayerId, isNull);
    expect(engine.state.game.isStarted, isTrue);
    expect(nextAutopilotStep(engine.state.game, timers.nowMicros), isNull);
    // Watching only.
    await press('c', 200000);
    expect(duel().signal.times, isEmpty);
    // The host cannot open the buzzer in between.
    await send(const ReopenBuzzerEvent());
    expect(duel().isRunning, isTrue);

    await toSignal();
    await press('a', 400000);
    await press('b', 300000);
    await advance(0);
    expect(duel().winnerId, 'b');
    expect(duel().byLot, isFalse);
    expect(round().activePlayerId, 'b');
    expect(queue(), ['b', 'a', 'c']);
    // Speed points follow the press on the question.
    expect(round().acceptedElapsedMicros['b'], 1000400);
    await send(const JudgeBuzzerEvent(wasCorrect: true));
    expect(engine.state.game.scores.byPlayer['b'], 10);
  });

  test('the time of the question stands still', () async {
    await play({'a': 1000000, 'b': 1000000});
    await advance(duel().signal.signalAtMicros - timers.nowMicros);
    await advance(3000000);
    await advance(3000000);
    expect(round().question, isNotNull);
    expect(round().status, RoundStatus.locked);
  });

  test('a false start loses, and so does not pressing', () async {
    await play({'a': 1000000, 'b': 1000000, 'c': 1000000});
    await press('a', -500000);
    await toSignal();
    await press('c', 700000);
    expect(duel().isRunning, isTrue);
    await advance(1000000);
    expect(round().activePlayerId, 'c');
    expect(queue().first, 'c');
  });

  test('the same time again: another duel, only between those', () async {
    await play({'a': 1000000, 'b': 1000000, 'c': 1000000});
    final first = duel().signal.signalAtMicros;
    await toSignal();
    await press('c', 500000);
    await press('b', 300000);
    await press('a', 300500);
    await advance(0);
    expect(duel().round, 2);
    expect(duel().playerIds, unorderedEquals(['a', 'b']));
    expect(duel().placed, ['c']);
    // A late press for the first signal is no false start for the second.
    await press('a', 0, signal: first);
    expect(duel().signal.falseStarts, isEmpty);
    await toSignal();
    await press('a', 200000);
    await press('b', 300000);
    await advance(0);
    expect(queue(), ['a', 'b', 'c']);
  });

  test('after three duels without a winner the lot decides', () async {
    await play({'a': 1000000, 'b': 1000000});
    for (var i = 1; i <= 3; i++) {
      expect(duel().round, i);
      await press('a', -1);
      await press('b', -1);
      await advance(0);
    }
    expect(duel().byLot, isTrue);
    expect(round().activePlayerId, isIn(['a', 'b']));
    expect(round().activePlayerId, duel().winnerId);
  });

  test('nobody presses: it goes on by itself until the lot', () async {
    await play({'a': 1000000, 'b': 1000000});
    for (var i = 0; i < 3; i++) {
      await toSignal(4000000);
    }
    expect(duel().byLot, isTrue);
    expect(round().activePlayerId, isNotNull);
  });

  test('a lost connection loses at once', () async {
    await play({'a': 1000000, 'b': 1000000});
    await send(const PlayerLeftEvent('a'));
    await advance(0);
    expect(round().activePlayerId, 'b');
    expect(duel().byLot, isFalse);
  });

  test('everybody is gone: the duel still ends', () async {
    await play({'a': 1000000, 'b': 1000000});
    await send(const KickPlayerEvent('a'));
    await send(const PlayerLeftEvent('b'));
    await advance(0);
    expect(round().duel?.isRunning ?? false, isFalse);
    expect(round().activePlayerId, 'b');
  });

  test('members of one team need no duel', () async {
    await play({'a': 1000000, 'b': 1000000}, teams: {'a': 'x', 'b': 'x'});
    expect(round().duel, isNull);
    expect(round().activePlayerId, isNotNull);

    await play(
      {'a': 1000000, 'b': 1000100, 'c': 1000200},
      teams: {'a': 'x', 'b': 'x', 'c': 'y'},
    );
    expect(duel().playerIds, ['a', 'c']);
  });

  test('ending the round ends the duel', () async {
    await play({'a': 1000000, 'b': 1000000});
    await send(const EndRoundEvent());
    expect(round().duel, isNull);
  });

  test('a saved game goes on with a new signal', () async {
    await play({'a': 1000000, 'b': 1000000});
    await press('a', -1);
    final saved = GameState.fromJson(engine.state.game.toJson());
    expect(saved.round.duel, duel());
    timers.nowMicros += 60000000;
    create(restored: saved.copyWith(recoveryPaused: true));
    await send(const ResumeRecoveredGameEvent(RecoveryTimerPolicy.savedTime));
    expect(duel().signal.falseStarts, isEmpty);
    expect(duel().signal.signalAtMicros, greaterThan(timers.nowMicros));
    await toSignal();
    await press('a', 300000);
    await press('b', 400000);
    await advance(0);
    expect(round().activePlayerId, 'a');
  });
}
