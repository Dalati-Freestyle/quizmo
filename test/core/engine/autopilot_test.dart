/// Autopilot: a quiz without a quizmaster (#103). Only ordinary engine
/// events, simulated with the preview's clock.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/simulation/simulation_clock.dart';

const tf = TrueFalseQuestion(
  id: 'tf',
  prompt: 'TF',
  correctAnswer: true,
  timeLimit: Duration(seconds: 10),
);
const openQuestion = ShortAnswerQuestion(
  id: 'open',
  prompt: 'Open',
  acceptedAnswers: ['x'],
  timeLimit: Duration.zero,
);
const buzz = BuzzerQuestion(id: 'buzz', prompt: 'Buzz', expectedAnswer: 'b');

SubmitAnswerEvent answer(String player, SimulationClock clock) =>
    SubmitAnswerEvent(
      ShortAnswer(
        playerId: player,
        questionId: 'open',
        clientTimestampMicros: clock.nowMicros,
        clockOffsetMicros: 0,
        text: 'x',
      ),
    );

void main() {
  test('only questions without a judge are played', () {
    const game = GameState(
      questionBank: [buzz, tf, openQuestion],
      isStarted: true,
    );
    expect(autopilotPlays(game, buzz), isFalse);
    expect(autopilotPlays(game, tf), isTrue);
    expect(autopilotNextQuestion(game)?.id, 'tf');
    expect(
      autopilotNextQuestion(game.copyWith(completedQuestionIds: {'tf'}))?.id,
      'open',
    );
    expect(autopilotPlays(game.copyWith(verbalAnswers: true), tf), isFalse);
  });

  test('plays a whole quiz with pauses, then finishes it', () async {
    final clock = SimulationClock();
    final engine = QuizEngineBloc(
      questionBank: const [tf, buzz, openQuestion],
      now: () => clock.nowMicros,
      createTimer: clock.schedule,
    );
    addTearDown(engine.close);
    Future<void> send(QuizEngineEvent event) async {
      engine.add(event);
      await pumpEventQueue();
    }

    await send(const StartGameEvent());
    await send(const PlayerJoinedEvent(Player(id: 'p', name: 'P')));
    engine.autopilot.start(
      const AutopilotSettings(
        pauseBeforeQuestion: Duration(seconds: 2),
        pauseAfterReveal: Duration(seconds: 3),
      ),
    );
    expect(engine.autopilot.planned?.event, const StartRoundEvent('tf'));
    await clock.advance(const Duration(seconds: 2));
    expect(engine.state.game.round.question?.id, 'tf');
    // The engine's own time limit closes the question, the autopilot shows
    // the solution.
    await clock.advance(const Duration(seconds: 13));
    expect(engine.state.game.round.status, RoundStatus.revealed);
    // After the solution pause the buzzer question is skipped.
    await clock.advance(const Duration(seconds: 3));
    expect(engine.state.game.round.question?.id, 'open');
    // Without a time limit it waits for everybody, however long it takes.
    await clock.advance(const Duration(minutes: 30));
    expect(engine.state.game.round.status, RoundStatus.acceptingAnswers);
    expect(engine.autopilot.planned, isNull);
    expect(autopilotWaitsFor(engine.state.game), 1);
    await send(answer('p', clock));
    expect(engine.state.game.completedQuestionIds, contains('open'));
    await clock.advance(const Duration(seconds: 3));
    expect(engine.state.game.isFinished, isTrue);
    expect(engine.state.game.completedQuestionIds, isNot(contains('buzz')));
  });

  test('the host can take over at any time', () async {
    final clock = SimulationClock();
    final engine = QuizEngineBloc(
      questionBank: const [tf],
      now: () => clock.nowMicros,
      createTimer: clock.schedule,
    );
    addTearDown(engine.close);
    engine.add(const StartGameEvent());
    await pumpEventQueue();
    engine.autopilot.start();
    expect(engine.autopilot.enabled, isTrue);
    engine.autopilot.stop();
    await clock.advance(const Duration(seconds: 30));
    expect(engine.state.game.round.question, isNull);
    expect(engine.autopilot.planned, isNull);
  });

  test('plays a whole Meme-Party without clocks (#135)', () async {
    final clock = SimulationClock();
    final engine = QuizEngineBloc(
      meme: MemeState.start(
        const MemeFormat(
          sets: [MemeSetRef(id: 's', versionId: 'v', name: 's')],
          rounds: 2,
        ),
        [
          for (var i = 0; i < 4; i++)
            MemeImage(
              asset: MediaAsset(
                id: '$i'.padRight(64, '0'),
                mimeType: 'image/png',
              ),
            ),
        ],
      ),
      now: () => clock.nowMicros,
      createTimer: clock.schedule,
    );
    addTearDown(engine.close);
    Future<void> send(QuizEngineEvent event) async {
      engine.add(event);
      await pumpEventQueue();
    }

    MemeState meme() => engine.state.game.meme!;
    for (final id in ['a', 'b', 'c']) {
      await send(PlayerJoinedEvent(Player(id: id, name: id)));
    }
    await send(const StartGameEvent());
    await send(const SetMemeNoTimeLimitsEvent(true));
    await send(const SetMemeManualVotingEvent(true));
    engine.autopilot.start(
      const AutopilotSettings(
        pauseBeforeQuestion: Duration(seconds: 2),
        pauseAfterReveal: Duration(seconds: 3),
      ),
    );
    await clock.advance(const Duration(seconds: 2));
    expect(meme().phase, MemePhase.writing);
    expect(meme().deadlineMicros, isNull);
    Future<void> handIn(String id) => send(
      SubmitMemeEvent(
        playerId: id,
        entry: MemeEntry(imageId: meme().assignments[id]!),
      ),
    );
    // Nothing happens before everybody handed in.
    await clock.advance(const Duration(minutes: 30));
    expect(meme().phase, MemePhase.writing);
    await handIn('a');
    await handIn('b');
    await clock.advance(const Duration(minutes: 5));
    expect(meme().phase, MemePhase.writing);
    await handIn('c');
    expect(meme().phase, MemePhase.voting);
    // Everybody rates the first meme: after the short pause it moves on.
    final author = meme().currentAuthorId!;
    for (final voter in ['a', 'b', 'c']) {
      if (voter == author) continue;
      await send(
        RateMemeEvent(playerId: voter, votingIndex: 0, vote: MemeVote.like),
      );
    }
    expect(meme().votesComplete, isTrue);
    expect(meme().deadlineMicros, isNull);
    expect(
      engine.autopilot.planned?.event,
      const NextMemeEvent(votingIndex: 0),
    );
    await clock.advance(memeVotePause);
    expect(meme().votingIndex, 1);
    Future<void> rateAll() async {
      while (meme().phase == MemePhase.voting) {
        final index = meme().votingIndex;
        final author = meme().currentAuthorId!;
        // An unrated meme stays on stage.
        await clock.advance(const Duration(minutes: 5));
        expect(meme().votingIndex, index);
        for (final voter in ['a', 'b', 'c']) {
          if (voter == author ||
              !engine.state.game.players.containsKey(voter)) {
            continue;
          }
          await send(
            RateMemeEvent(
              playerId: voter,
              votingIndex: index,
              vote: MemeVote.like,
            ),
          );
        }
        await clock.advance(memeVotePause);
      }
    }

    await rateAll();
    expect(meme().phase, MemePhase.roundResult);
    // The second round: 'c' loses the connection and is waited for until
    // the host removes them.
    await clock.advance(const Duration(seconds: 3));
    expect(meme().round, 2);
    await handIn('a');
    await handIn('b');
    await send(const PlayerLeftEvent('c'));
    await clock.advance(const Duration(minutes: 5));
    expect(meme().phase, MemePhase.writing);
    await send(const KickPlayerEvent('c'));
    expect(meme().phase, MemePhase.voting);
    await rateAll();
    expect(meme().phase, MemePhase.roundResult);
    await clock.advance(const Duration(seconds: 3));
    expect(meme().phase, MemePhase.finished);
  });

  group('phases without a time limit end when everybody is done (#225)', () {
    late SimulationClock clock;
    late QuizEngineBloc engine;
    Future<void> send(QuizEngineEvent event) async {
      engine.add(event);
      await pumpEventQueue();
    }

    void open(QuizEngineBloc Function(SimulationClock clock) create) {
      clock = SimulationClock();
      engine = create(clock);
      addTearDown(engine.close);
    }

    test(
      'a disconnected player is waited for until the host removes them',
      () async {
        open(
          (clock) => QuizEngineBloc(
            questionBank: const [openQuestion],
            now: () => clock.nowMicros,
            createTimer: clock.schedule,
          ),
        );
        await send(const PlayerJoinedEvent(Player(id: 'a', name: 'A')));
        await send(const PlayerJoinedEvent(Player(id: 'b', name: 'B')));
        await send(const StartGameEvent());
        await send(const StartRoundEvent('open'));
        engine.autopilot.start();
        await send(const PlayerLeftEvent('b'));
        await send(answer('a', clock));
        await clock.advance(const Duration(minutes: 30));
        expect(engine.state.game.round.status, RoundStatus.acceptingAnswers);
        expect(autopilotWaitsFor(engine.state.game), 1);
        expect(engine.autopilot.planned, isNull);
        await send(const KickPlayerEvent('b'));
        await clock.advance(const Duration(seconds: 1));
        expect(engine.state.game.round.status, RoundStatus.revealed);
      },
    );

    test('the same holds without the autopilot', () async {
      open(
        (clock) => QuizEngineBloc(
          questionBank: const [openQuestion],
          now: () => clock.nowMicros,
          createTimer: clock.schedule,
        ),
      );
      await send(const PlayerJoinedEvent(Player(id: 'a', name: 'A')));
      await send(const PlayerJoinedEvent(Player(id: 'b', name: 'B')));
      await send(const StartGameEvent());
      await send(const StartRoundEvent('open'));
      await send(const PlayerLeftEvent('b'));
      await send(answer('a', clock));
      expect(engine.state.game.answerProgress.expected, 2);
      expect(engine.state.game.round.status, RoundStatus.acceptingAnswers);
      await send(const KickPlayerEvent('b'));
      expect(engine.state.game.round.status, RoundStatus.revealed);
    });

    test('poker stakes close with the last team that is there', () async {
      open(
        (clock) => QuizEngineBloc(
          questionBank: const [openQuestion],
          teams: const {
            'x': Team(id: 'x', name: 'X', colorValue: 1),
            'y': Team(id: 'y', name: 'Y', colorValue: 2),
            'empty': Team(id: 'empty', name: 'Z', colorValue: 3),
          },
          pokerStartingChips: 100,
          now: () => clock.nowMicros,
          createTimer: clock.schedule,
        ),
      );
      await send(
        const PlayerJoinedEvent(Player(id: 'a', name: 'A', teamId: 'x')),
      );
      await send(
        const PlayerJoinedEvent(Player(id: 'b', name: 'B', teamId: 'y')),
      );
      await send(const StartGameEvent());
      await send(const StartRoundEvent('open'));
      engine.autopilot.start();
      Future<void> bet(String player, int wager) => send(
        PlacePokerWagerEvent(
          playerId: player,
          wager: wager,
          questionId: 'open',
        ),
      );
      await bet('a', 1);
      await clock.advance(const Duration(minutes: 5));
      expect(engine.state.game.poker!.betting, isTrue);
      expect(autopilotWaitsFor(engine.state.game), 1);
      // Sitting out counts as done; a team without players is not waited for.
      await send(const PlayerLeftEvent('b'));
      await bet('b', 0);
      await clock.advance(autopilotDonePause);
      expect(engine.state.game.poker!.betting, isFalse);
      expect(autopilotWaitsFor(engine.state.game), 1);
    });

    test('a vote on creative tasks waits for every vote', () async {
      open(
        (clock) => QuizEngineBloc(
          questionBank: const [
            CreativeQuestion(
              id: 'open',
              prompt: 'P',
              judging: CreativeJudging.vote,
              timeLimit: Duration.zero,
            ),
          ],
          now: () => clock.nowMicros,
          createTimer: clock.schedule,
        ),
      );
      for (final id in ['a', 'b']) {
        await send(PlayerJoinedEvent(Player(id: id, name: id)));
      }
      await send(const StartGameEvent());
      await send(const StartRoundEvent('open'));
      engine.autopilot.start();
      for (final id in ['a', 'b']) {
        await send(
          SubmitAnswerEvent(
            CreativeAnswer(
              playerId: id,
              questionId: 'open',
              clientTimestampMicros: clock.nowMicros,
              clockOffsetMicros: 0,
              text: id,
            ),
          ),
        );
      }
      RoundState round() => engine.state.game.round;
      expect(round().voting, isTrue);
      await clock.advance(const Duration(minutes: 5));
      expect(round().voting, isTrue);
      for (final id in ['a', 'b']) {
        final other = round().gallery.firstWhere((e) => e.playerId != id);
        await send(CastVoteEvent(playerId: id, entryId: other.id));
      }
      await clock.advance(autopilotDonePause);
      expect(round().status, RoundStatus.revealed);
    });
  });

  test('pauses are whole seconds in a wide range', () {
    expect(AutopilotSettings.parsePause(' 600 '), const Duration(minutes: 10));
    for (final wrong in ['', '0', '3601', 'x']) {
      expect(AutopilotSettings.parsePause(wrong), isNull);
    }
  });
}
