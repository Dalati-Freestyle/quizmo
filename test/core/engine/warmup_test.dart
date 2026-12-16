/// The reaction game of the lobby (#174).
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';

const _epoch = 1700000000000000;

void main() {
  late QuizEngineBloc engine;
  var now = _epoch;
  WarmupState? warmup() => engine.state.game.warmup;
  Future<void> send(QuizEngineEvent event) async {
    engine.add(event);
    await pumpEventQueue();
  }

  /// A press [millis] after the signal that arrives [late] milliseconds later.
  Future<void> press(
    String id,
    int millis, {
    int late = 50,
    bool synced = true,
  }) {
    final at = warmup()!.signalAtMicros + millis * 1000;
    now = math.max(now, at + late * 1000);
    return send(
      WarmupPressEvent(playerId: id, hostTimestampMicros: at, synced: synced),
    );
  }

  setUp(() async {
    now = _epoch;
    engine = QuizEngineBloc(
      questionBank: const [TrueFalseQuestion(id: 'q', prompt: '?')],
      now: () => now,
      random: math.Random(2),
    );
    for (final id in ['a', 'b', 'c', 'd']) {
      await send(PlayerJoinedEvent(Player(id: id, name: id)));
    }
    await send(const StartWarmupEvent());
  });
  tearDown(() => engine.close());

  test('the signal comes at a random moment ahead', () async {
    final wait = warmup()!.signalAtMicros - _epoch;
    expect(wait, inInclusiveRange(2000000, 6000000));
    expect(warmup()!.phaseAt(_epoch), WarmupPhase.waiting);
    expect(warmup()!.phaseAt(warmup()!.signalAtMicros), WarmupPhase.go);
    expect(
      warmup()!.phaseAt(warmup()!.signalAtMicros + 3000000),
      WarmupPhase.over,
    );
    await send(const StartWarmupEvent());
    expect(warmup()!.run, 2);
    expect(warmup()!.signalAtMicros - now, isNot(wait));
  });

  test('ranked by host time, not by arrival; ties share a place', () async {
    await press('b', 400, late: 10);
    await press('a', 250, late: 900); // slow connection, fast reaction
    await press('c', 400);
    expect(warmup()!.ranking.map((e) => (e.$1, e.$2)), [
      ('a', 1),
      ('b', 2),
      ('c', 2),
    ]);
    // One press per run.
    await press('b', 200);
    expect(warmup()!.times['b'], 400000);
  });

  test('false starts, guesses, late and unsynchronised presses', () async {
    await press('a', -300);
    await press('b', 60);
    await press('c', 3500);
    await press('d', 300, synced: false);
    expect(warmup()!.falseStarts, {'a', 'b'});
    expect(warmup()!.unsynced, {'d'});
    expect(warmup()!.best, isEmpty);
    expect(warmup()!.hasPressed('c'), isFalse);
    await send(WarmupPressEvent(playerId: 'x', hostTimestampMicros: now));
    expect(warmup()!.hasPressed('x'), isFalse);
  });

  test('the best time stays over the runs', () async {
    await press('a', 300);
    await send(const StartWarmupEvent());
    expect(warmup()!.hasPressed('a'), isFalse);
    await press('a', 500);
    expect(warmup()!.best['a'], 300000);
    await send(const StartWarmupEvent());
    await press('a', 200);
    expect(warmup()!.best['a'], 200000);
    final json =
        jsonDecode(jsonEncode(warmup()!.toJson())) as Map<String, dynamic>;
    expect(WarmupState.fromJson(json), warmup());
    expect(engine.state.game.redactedForPlayers().warmup, warmup());
  });

  test('ends with the quiz and leaves no trace', () async {
    await press('a', 300);
    await send(const StartGameEvent());
    expect(warmup(), isNull);
    expect(engine.state.game.scores.history, isEmpty);
    expect(engine.state.game.reportRounds, isEmpty);
    await send(const StartWarmupEvent());
    expect(warmup(), isNull, reason: 'only in the lobby');
  });

  test('the host can stop it', () async {
    await send(const StopWarmupEvent());
    expect(warmup(), isNull);
  });
}
