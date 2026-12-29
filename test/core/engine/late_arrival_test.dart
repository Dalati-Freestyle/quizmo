/// The moment of a press or an answer decides around the time limit, not its
/// arrival (#235).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/session_recovery.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/engine/scoring_rules.dart';
import 'package:quizmo/core/models/models.dart';

import '../../support/manual_timers.dart';

const _limit = Duration(seconds: 10);
const _buzzer = BuzzerQuestion(
  id: 'q',
  prompt: 'Buzz',
  timeLimit: _limit,
  scoringRule: FixedPointsRule(correctPoints: 10),
);
const _choice = MultipleChoiceQuestion(
  id: 'q',
  prompt: 'Pick',
  options: [
    AnswerOption(id: 'x', label: 'X'),
    AnswerOption(id: 'y', label: 'Y'),
  ],
  correctOptionId: 'x',
  timeLimit: _limit,
);

void main() {
  late QuizEngineBloc engine;
  late ManualTimers timers;
  late int end;

  Future<void> send(QuizEngineEvent event) async {
    engine.add(event);
    await pumpEventQueue();
  }

  Future<void> advance(int millis) async {
    timers.advance(Duration(milliseconds: millis));
    await pumpEventQueue();
  }

  Future<void> start(
    Question question, {
    List<Joker> jokers = const [],
    bool teams = false,
  }) async {
    timers = ManualTimers()..nowMicros = 1000000;
    engine = QuizEngineBloc(
      questionBank: [question],
      teams: {
        if (teams)
          for (final id in ['a', 'b']) id: Team(id: id, name: id),
      },
      mode: teams ? const TeamMode() : const SoloMode(),
      jokers: jokers,
      draftGrace: QuizEngineBloc.defaultDraftGrace,
      expiryGrace: QuizEngineBloc.defaultExpiryGrace,
      now: () => timers.nowMicros,
      createTimer: timers.create,
    );
    addTearDown(engine.close);
    for (final id in ['a', 'b']) {
      await send(
        PlayerJoinedEvent(Player(id: id, name: id, teamId: teams ? id : null)),
      );
    }
    await send(const StartRoundEvent('q'));
    end = timers.nowMicros + _limit.inMicroseconds;
  }

  RoundState round() => engine.state.game.round;

  Future<void> press(String player, int at) => send(
    BuzzerPressEvent(
      BuzzerPress(
        playerId: player,
        questionId: 'q',
        clientTimestampMicros: at,
        clockOffsetMicros: 0,
      ),
    ),
  );
  Future<void> pick(String player, int at) => send(
    SubmitAnswerEvent(
      MultipleChoiceAnswer(
        playerId: player,
        questionId: 'q',
        clientTimestampMicros: at,
        clockOffsetMicros: 0,
        optionId: 'x',
      ),
    ),
  );

  group('buzzer', () {
    test('a press from before the end counts when it arrives after', () async {
      await start(_buzzer);
      await advance(10000);
      expect(round().status, RoundStatus.locked);
      expect(round().checkingLate, isTrue);
      await advance(400);
      await press('a', end - 1000);
      expect(round().buzzerQueue, hasLength(1));
      await advance(350);
      expect(round().activePlayerId, 'a');
      expect(round().checkingLate, isFalse);
    });

    test('a press from after the end never counts', () async {
      await start(_buzzer);
      await advance(10000);
      await press('a', end);
      await press('b', end + 5000);
      expect(round().buzzerQueue, isEmpty);
      await advance(1000);
      expect(round().status, RoundStatus.locked);
      expect(round().checkingLate, isFalse);
      expect(round().activePlayerId, isNull);
      await press('a', end - 1000);
      expect(round().buzzerQueue, isEmpty, reason: 'the wait is over');
    });

    test('the end does not cut off the wait for slower devices', () async {
      await start(_buzzer);
      await advance(9900);
      await press('a', end - 100000);
      await advance(100);
      expect(round().checkingLate, isTrue);
      expect(round().activePlayerId, isNull);
      await press('b', end - 150000);
      await advance(250);
      expect(round().activePlayerId, 'b');
    });

    test('nobody left who could press: no wait', () async {
      await start(_buzzer);
      for (final id in ['a', 'b']) {
        await send(PlayerLeftEvent(id));
      }
      await advance(10000);
      expect(round().status, RoundStatus.locked);
      expect(round().checkingLate, isFalse);
    });

    test('saved during the wait, the game goes on in a clear state', () async {
      await start(_buzzer);
      await advance(10000);
      expect(round().checkingLate, isTrue);
      final saved = RoundState.fromJson(round().toJson());
      expect(saved.checkingLate, isTrue);
      final game = engine.state.game.copyWith(recoveryPaused: true);
      final restored = QuizEngineBloc(
        questionBank: const [_buzzer],
        restoredGame: game,
        recoverySessionId: newRecoveryId(),
        expiryGrace: QuizEngineBloc.defaultExpiryGrace,
        now: () => timers.nowMicros,
        createTimer: timers.create,
      );
      addTearDown(restored.close);
      restored.add(
        const ResumeRecoveredGameEvent(RecoveryTimerPolicy.savedTime),
      );
      await pumpEventQueue();
      await advance(0);
      await advance(1000);
      expect(restored.state.game.round.status, RoundStatus.locked);
      expect(restored.state.game.round.checkingLate, isFalse);
    });
  });

  group('answers', () {
    test('sent in time, arrived late: counts, and then nobody waits', () async {
      await start(_choice);
      await pick('b', timers.nowMicros);
      await advance(10000);
      expect(round().status, RoundStatus.locked);
      expect(round().checkingLate, isTrue);
      await advance(300);
      await pick('a', end - 1);
      expect(round().answers.keys, containsAll(['a', 'b']));
      expect(round().checkingLate, isFalse);
    });

    test('sent after the end: does not count', () async {
      await start(_choice);
      await advance(10000);
      await pick('a', end);
      expect(round().answers, isEmpty);
    });

    test('nothing is revealed while late answers are checked', () async {
      await start(_choice);
      await advance(10000);
      await send(const RevealRoundEvent());
      expect(round().status, RoundStatus.locked);
      await pick('a', end - 1);
      await pick('b', end - 1);
      expect(round().status, RoundStatus.revealed);
      expect(engine.state.game.scores.scoreOf('a'), greaterThan(0));
    });

    test('drafts and late answers share one wait', () async {
      await start(_choice);
      await advance(10000);
      await advance(999);
      expect(round().checkingLate, isTrue);
      await advance(1);
      expect(round().checkingLate, isFalse);
    });

    test('extra time: every team has its own end', () async {
      await start(
        _choice,
        teams: true,
        jokers: const [ExtraTimeJoker(seconds: 5)],
      );
      await send(const UseJokerEvent(jokerId: 'extraTime', playerId: 'a'));
      await advance(10200);
      expect(round().status, RoundStatus.acceptingAnswers);
      await pick('b', end + 1);
      expect(round().answers, isEmpty);
      await pick('b', end - 1);
      expect(round().answers.keys, ['b']);
      await advance(4800);
      expect(round().checkingLate, isTrue);
      await pick('a', end + 4999999);
      expect(round().answers.keys, containsAll(['a', 'b']));
      expect(round().checkingLate, isFalse);
    });
  });
}
