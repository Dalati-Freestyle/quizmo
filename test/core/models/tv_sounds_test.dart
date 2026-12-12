/// The short sounds of the TV, decided from the guest snapshot alone.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';

const kEpoch = 1700000000000000;

BuzzerPress _press(String playerId, int at) => BuzzerPress(
  playerId: playerId,
  questionId: 'b',
  clientTimestampMicros: at,
  clockOffsetMicros: 0,
);

void main() {
  late QuizEngineBloc engine;
  late TvStingCues cues;
  late List<TvSting> stings;
  var now = kEpoch;

  Future<void> send(QuizEngineEvent event) async {
    engine.add(event);
    await pumpEventQueue();
  }

  /// What a step of the host sounds like on the TV.
  Future<List<TvSting>> after(QuizEngineEvent event) async {
    stings.clear();
    await send(event);
    return [...stings];
  }

  setUp(() async {
    now = kEpoch;
    engine = QuizEngineBloc(
      questionBank: const [
        TrueFalseQuestion(id: 'q', prompt: 'Q?', correctAnswer: true),
        BuzzerQuestion(id: 'b', prompt: 'B?', expectedAnswer: 'b'),
      ],
      now: () => now,
    );
    cues = TvStingCues();
    stings = [];
    // The TV is connected from the lobby on.
    cues.snapshot(engine.state.game.redactedForPlayers());
    engine.stream.listen((state) {
      final sting = cues.snapshot(state.game.redactedForPlayers());
      if (sting != null) stings.add(sting);
    });
    await send(const StartGameEvent());
    await send(const PlayerJoinedEvent(Player(id: 'p', name: 'Pia')));
    await send(const PlayerJoinedEvent(Player(id: 'r', name: 'Rob')));
  });
  tearDown(() => engine.close());

  test('question start, reveal and winner sound exactly once', () async {
    expect(stings, isEmpty, reason: 'start and joins are silent');
    expect(await after(const StartRoundEvent('q')), [TvSting.question]);
    expect(
      await after(
        const SubmitAnswerEvent(
          TrueFalseAnswer(
            playerId: 'p',
            questionId: 'q',
            clientTimestampMicros: kEpoch,
            clockOffsetMicros: 0,
            value: true,
          ),
        ),
      ),
      isEmpty,
      reason: 'an answer is never heard',
    );
    expect(await after(const EndRoundEvent()), [TvSting.reveal]);
    expect(engine.state.game.round.status, RoundStatus.revealed);
    // Settings and roster changes after the reveal repeat nothing.
    expect(await after(const SetChatSettingsEvent(onTv: true)), isEmpty);
    expect(await after(const StartRoundEvent('b')), [TvSting.question]);
    expect(await after(const EndRoundEvent()), [TvSting.reveal]);
    expect(await after(const FinishQuizEvent()), [TvSting.winner]);
    expect(engine.state.game.isFinished, isTrue);
    expect(await after(const SetChatSettingsEvent(onTv: false)), isEmpty);
  });

  test('only the first buzz of a buzzer round sounds', () async {
    expect(await after(const StartRoundEvent('b')), [TvSting.question]);
    expect(await after(BuzzerPressEvent(_press('p', now + 10))), [
      TvSting.buzz,
    ]);
    expect(await after(BuzzerPressEvent(_press('r', now + 20))), isEmpty);
    expect(await after(const LockBuzzerEvent()), isEmpty);
    expect(engine.state.game.round.activePlayerId, 'p');
    // A wrong answer and the reopened buzzer are no new question …
    final reopened = [
      ...await after(const JudgeBuzzerEvent(wasCorrect: false)),
      // The floor goes to the second press: no new buzz.
      ...await after(const JudgeBuzzerEvent(wasCorrect: false)),
      ...await after(const ReopenBuzzerEvent(forAll: true)),
    ];
    expect(reopened, isNot(contains(TvSting.question)));
    expect(reopened, isNot(contains(TvSting.buzz)));
    // … but the next round of buzzing has a first buzz again.
    expect(engine.state.game.round.status, RoundStatus.acceptingAnswers);
    expect(engine.state.game.round.buzzerQueue, isEmpty);
    now += 1000000;
    expect(await after(BuzzerPressEvent(_press('r', now + 10))), [
      TvSting.buzz,
    ]);
  });

  test('nothing sounds on the first snapshot after (re)connecting', () async {
    await send(const StartRoundEvent('q'));
    // A TV that joins while the question runs.
    final late = TvStingCues();
    expect(late.snapshot(engine.state.game.redactedForPlayers()), isNull);
    expect(tvSting(null, engine.state.game.redactedForPlayers()), isNull);
    await send(const EndRoundEvent());
    final revealed = engine.state.game.redactedForPlayers();
    expect(late.snapshot(revealed), TvSting.reveal);

    // It loses the connection, misses the next question and comes back.
    late.reset();
    await send(const StartRoundEvent('b'));
    expect(late.snapshot(engine.state.game.redactedForPlayers()), isNull);
    await send(BuzzerPressEvent(_press('p', now + 10)));
    expect(
      late.snapshot(engine.state.game.redactedForPlayers()),
      TvSting.buzz,
      reason: 'the next moment is heard again',
    );

    // Joining on the final stage is silent as well.
    await send(const LockBuzzerEvent());
    await send(const JudgeBuzzerEvent(wasCorrect: true));
    await send(const EndRoundEvent());
    await send(const FinishQuizEvent());
    expect(engine.state.game.isFinished, isTrue);
    expect(
      TvStingCues().snapshot(engine.state.game.redactedForPlayers()),
      isNull,
    );
  });

  test('nothing sounds while the host switched the sounds off', () async {
    await send(const SetTvSoundsEvent(false));
    expect(await after(const StartRoundEvent('q')), isEmpty);
    expect(await after(const EndRoundEvent()), isEmpty);
    expect(await after(const StartRoundEvent('b')), isEmpty);
    expect(await after(BuzzerPressEvent(_press('p', now + 10))), isEmpty);
    // Switching them on in the middle repeats nothing that happened.
    expect(await after(const SetTvSoundsEvent(true)), isEmpty);
    await send(const LockBuzzerEvent());
    await send(const JudgeBuzzerEvent(wasCorrect: true));
    await send(const EndRoundEvent());
    await send(const SetTvSoundsEvent(false));
    expect(await after(const FinishQuizEvent()), isEmpty);
  });

  test('deferred solutions: no reveal sound before the end', () async {
    const guest = GameState(
      isStarted: true,
      revealMode: SolutionRevealMode.atEnd,
      round: RoundState(
        status: RoundStatus.acceptingAnswers,
        question: TrueFalseQuestion(id: 'q', prompt: 'Q?', correctAnswer: true),
        startedAtHostMicros: kEpoch,
      ),
    );
    final closed = guest
        .copyWith(round: guest.round.copyWith(status: RoundStatus.revealed))
        .redactedForPlayers();
    expect(tvSting(guest.redactedForPlayers(), closed), isNull);
  });

  group('countdown', () {
    const running = GameState(
      isStarted: true,
      round: RoundState(
        status: RoundStatus.acceptingAnswers,
        question: TrueFalseQuestion(id: 'q', prompt: 'Q?', correctAnswer: true),
        startedAtHostMicros: kEpoch,
      ),
    );
    Duration ms(int value) => Duration(milliseconds: value);

    test('the seconds of the final countdown', () {
      expect(tvCountdownSecond(null), isNull);
      expect(tvCountdownSecond(ms(5001)), isNull);
      expect(tvCountdownSecond(ms(5000)), 5);
      expect(tvCountdownSecond(ms(4001)), 5);
      expect(tvCountdownSecond(ms(4000)), 4);
      expect(tvCountdownSecond(ms(1)), 1);
      expect(tvCountdownSecond(Duration.zero), isNull);
    });

    test('one tick per second for the last five seconds', () {
      final cues = TvStingCues()..snapshot(running);
      expect(running.round.timerStartedAtHostMicros, isNotNull);
      final ticks = <int>[];
      // The TV looks at the clock every 200 ms, from 8 s down to 0.
      for (var left = 8000; left >= 0; left -= 200) {
        if (cues.clock(ms(left)) == TvSting.tick) ticks.add(left);
      }
      expect(ticks, [5000, 4000, 3000, 2000, 1000]);
      // The clock is gone (answers closed): silence.
      expect(cues.clock(null), isNull);
    });

    test('a TV that joins in the countdown starts with the next second', () {
      final cues = TvStingCues()..snapshot(running);
      expect(cues.clock(ms(3400)), isNull);
      expect(cues.clock(ms(3200)), isNull);
      expect(cues.clock(ms(3000)), TvSting.tick);
      expect(cues.clock(ms(2900)), isNull);
      // After a gap the second that is running stays silent again.
      cues.reset();
      expect(cues.clock(ms(2000)), isNull);
      cues.snapshot(running);
      expect(cues.clock(ms(1900)), isNull);
      expect(cues.clock(ms(1000)), TvSting.tick);
    });

    test('a standing clock, extra time and switched off sounds', () {
      final cues = TvStingCues()..snapshot(running);
      expect(cues.clock(ms(6000)), isNull);
      expect(cues.clock(ms(4900)), TvSting.tick);
      // Paused: the same instant again and again.
      expect(cues.clock(ms(4900)), isNull);
      expect(cues.clock(ms(4900)), isNull);
      // More time: the seconds coming back do not tick twice.
      expect(cues.clock(ms(9000)), isNull);
      expect(cues.clock(ms(5000)), TvSting.tick);
      cues.snapshot(running.copyWith(tvSounds: false));
      expect(cues.clock(ms(3900)), isNull);
      expect(cues.clock(ms(2900)), isNull);
    });
  });
}
