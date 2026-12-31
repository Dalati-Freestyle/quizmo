/// The buzzer opens for everybody at the same instant (#231).
library;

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

  Future<void> advance(int millis) async {
    timers.advance(Duration(milliseconds: millis));
    await pumpEventQueue();
  }

  RoundState round() => engine.state.game.round;
  BuzzerRelease release() => round().release!;

  void create({GameState? restored, int? pokerChips}) {
    engine = QuizEngineBloc(
      questionBank: const [_question],
      teams: pokerChips == null
          ? const {}
          : {
              for (final id in ['a', 'b']) id: Team(id: id, name: id),
            },
      mode: pokerChips == null ? const SoloMode() : const TeamMode(),
      pokerStartingChips: pokerChips,
      autoContinueBuzzer: false,
      buzzerLead: QuizEngineBloc.defaultBuzzerLead,
      now: () => timers.nowMicros,
      createTimer: timers.create,
      restoredGame: restored,
    );
    addTearDown(engine.close);
  }

  Future<void> start({Set<String> reporters = const {'a', 'b'}}) async {
    timers = ManualTimers()..nowMicros = 1000000;
    create();
    engine.readyReporters.addAll(reporters);
    for (final id in ['a', 'b']) {
      await send(PlayerJoinedEvent(Player(id: id, name: id)));
    }
    await send(const StartRoundEvent('q'));
  }

  Future<void> ready(String id) =>
      send(BuzzerReadyEvent(playerId: id, run: release().run));

  Future<void> press(String id, {int? at}) => send(
    BuzzerPressEvent(
      BuzzerPress(
        playerId: id,
        questionId: 'q',
        clientTimestampMicros: at ?? timers.nowMicros,
        clockOffsetMicros: 0,
      ),
    ),
  );

  test('waits for every device, then opens for all at one moment', () async {
    await start();
    expect(release().isWaiting, isTrue);
    expect(round().timerStartedAtHostMicros, isNull);
    await ready('a');
    await ready('a');
    expect(release().isWaiting, isTrue);
    await advance(400);
    await ready('b');
    expect(release().opensAtMicros, timers.nowMicros + 1500000);
    expect(release().missingPlayerIds, isEmpty);
  });

  test('an early press does nothing and locks nobody out', () async {
    await start();
    await press('a');
    await ready('a');
    await ready('b');
    await press('a');
    await press('b', at: release().opensAtMicros! - 1);
    expect(round().buzzerQueue, isEmpty);
    expect(round().lockedOutPlayerIds, isEmpty);
    await advance(1500);
    await press('a');
    expect(round().fastestPress!.playerId, 'a');
  });

  test('a silent device holds the game for three seconds, and the host learns '
      'which', () async {
    await start();
    await ready('a');
    await advance(2999);
    expect(release().isWaiting, isTrue);
    await advance(1);
    expect(release().opensAtMicros, timers.nowMicros + 1500000);
    expect(release().missingPlayerIds, {'b'});
    final guest = engine.state.game.redactedForPlayers().round.release!;
    expect(guest.missingPlayerIds, isEmpty);
    expect(guest.opensAtMicros, release().opensAtMicros);
    // Its report comes too late to change anything.
    final before = release();
    await ready('b');
    expect(release(), before);
  });

  test('nobody waits for old devices and for those that are gone', () async {
    await start(reporters: {'a'});
    await ready('a');
    expect(release().isWaiting, isFalse);

    await start();
    await ready('a');
    await send(const PlayerLeftEvent('b'));
    expect(release().isWaiting, isFalse);
  });

  test('the time limit and the reaction time count from the release', () async {
    await start();
    await advance(1000);
    await ready('a');
    await ready('b');
    final opens = release().opensAtMicros!;
    expect(round().timerStartedAtHostMicros, opens);
    expect(round().elapsedAt(opens + 700), const Duration(microseconds: 700));
    await advance(1500 + 9999);
    expect(round().status, RoundStatus.acceptingAnswers);
    await advance(1);
    expect(round().status, isNot(RoundStatus.acceptingAnswers));
  });

  test('every reopening waits again, without those who missed', () async {
    await start();
    await ready('a');
    await ready('b');
    final first = release().run;
    await advance(1500);
    await press('a');
    await send(const LockBuzzerEvent());
    await send(const JudgeBuzzerEvent(wasCorrect: false));
    await send(const ReopenBuzzerEvent());
    expect(release().run, greaterThan(first));
    expect(release().isWaiting, isTrue);
    // A report of the first release does not count.
    await send(BuzzerReadyEvent(playerId: 'b', run: first));
    expect(release().isWaiting, isTrue);
    await ready('b');
    expect(release().isWaiting, isFalse);
  });

  test('betting comes first, then the devices get ready', () async {
    timers = ManualTimers()..nowMicros = 1000000;
    create(pokerChips: 100);
    engine.readyReporters.add('a');
    for (final id in ['a', 'b']) {
      await send(PlayerJoinedEvent(Player(id: id, name: id, teamId: id)));
    }
    await send(const StartRoundEvent('q'));
    expect(round().release, isNull);
    await send(
      const PlacePokerWagerEvent(playerId: 'a', questionId: 'q', wager: 10),
    );
    await send(const OpenPokerAnswersEvent());
    expect(release().isWaiting, isTrue);
    await ready('a');
    expect(release().isWaiting, isFalse);
  });

  test(
    'a saved game releases its buzzer again and keeps the used time',
    () async {
      await start(reporters: {});
      await advance(1500 + 4000);
      final saved = GameState.fromJson(engine.state.game.toJson());
      create(
        restored: saved.copyWith(
          recoveryPaused: true,
          hostTimeMicros: timers.nowMicros,
        ),
      );
      await send(const ResumeRecoveredGameEvent(RecoveryTimerPolicy.savedTime));
      expect(round().timerElapsedAt(release().opensAtMicros!).inSeconds, 4);
      await advance(1500 + 5999);
      expect(round().status, RoundStatus.acceptingAnswers);
      await advance(1);
      expect(round().status, isNot(RoundStatus.acceptingAnswers));
    },
  );
}
