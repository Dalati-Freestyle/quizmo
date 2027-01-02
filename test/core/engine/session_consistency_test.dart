/// The session stays consistent around the edges: undoing a roster change,
/// removed or merged players, resetting, recovering and the autopilot when
/// nobody is there to help it.
library;

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/simulation/simulation_clock.dart';

const _teams = {'a': Team(id: 'a', name: 'A'), 'b': Team(id: 'b', name: 'B')};
const _open = TrueFalseQuestion(
  id: 'q',
  prompt: 'Q',
  correctAnswer: true,
  timeLimit: Duration.zero,
);
const _soft = TrueFalseQuestion(
  id: 'soft',
  prompt: 'Soft',
  correctAnswer: true,
  timeLimit: Duration(seconds: 10),
  softTimeLimit: true,
);
const _board = JeopardyBoard(
  rowPoints: [100],
  categories: [
    JeopardyCategory(
      name: 'Mixed',
      cells: [JeopardyCell(questionId: 'soft')],
    ),
    JeopardyCategory(
      name: 'More',
      cells: [JeopardyCell(questionId: 'q')],
    ),
  ],
);

void main() {
  late SimulationClock clock;
  late QuizEngineBloc engine;

  Future<void> send(QuizEngineEvent event) async {
    engine.add(event);
    await pumpEventQueue();
  }

  GameState game() => engine.state.game;

  Future<void> start({
    List<Question> questions = const [_open],
    GameMode mode = const TeamMode(),
    int? chips,
    List<Joker> jokers = const [],
    JeopardyBoard? board,
    List<InfoSlide> slides = const [],
    MemeState? meme,
    bool teams = true,
  }) async {
    clock = SimulationClock();
    engine = QuizEngineBloc(
      questionBank: meme == null ? questions : const [],
      teams: teams ? _teams : const {},
      mode: mode,
      pokerStartingChips: chips,
      jokers: jokers,
      jeopardyBoard: board,
      slides: slides,
      meme: meme,
      random: math.Random(4),
      now: () => clock.nowMicros,
      createTimer: clock.schedule,
    );
    addTearDown(engine.close);
    for (final (id, team) in [('p1', 'a'), ('p2', 'a'), ('p3', 'b')]) {
      await send(
        PlayerJoinedEvent(
          Player(id: id, name: id, teamId: teams ? team : null),
        ),
      );
    }
    await send(const StartGameEvent());
  }

  MemeState party() => MemeState.start(
    const MemeFormat(
      sets: [MemeSetRef(id: 's', versionId: 'v', name: 's')],
      rounds: 2,
      writeSeconds: 60,
      voteSeconds: 20,
    ),
    [
      for (var i = 0; i < 6; i++)
        MemeImage(
          asset: MediaAsset(id: '$i'.padRight(64, '0'), mimeType: 'image/png'),
        ),
    ],
  );

  Future<void> handIn(String id) => send(
    SubmitMemeEvent(
      playerId: id,
      entry: MemeEntry(imageId: game().meme!.assignments[id]!),
    ),
  );

  SubmitAnswerEvent answer(String player) => SubmitAnswerEvent(
    TrueFalseAnswer(
      playerId: player,
      questionId: 'q',
      clientTimestampMicros: clock.nowMicros,
      clockOffsetMicros: 0,
      value: true,
    ),
  );

  group('undoing a rename only takes back the name', () {
    test('stakes placed since then stay', () async {
      await start(chips: 50);
      await send(const StartRoundEvent('q'));
      await send(const AdminRenameTeamEvent(teamId: 'a', name: 'Alpha'));
      await send(
        const PlacePokerWagerEvent(playerId: 'p3', questionId: 'q', wager: 20),
      );
      expect(game().poker!.wagers, {'b': 20});
      await send(const UndoRosterChangeEvent());
      expect(game().teams['a']!.name, 'A');
      expect(game().poker!.wagers, {'b': 20});
      expect(game().poker!.chips['b'], 30);
    });

    test('a team founded by a joining player stays', () async {
      await start(chips: 50);
      await send(const AdminRenameTeamEvent(teamId: 'a', name: 'Alpha'));
      await send(
        const PlayerJoinedEvent(
          Player(id: 'p4', name: 'p4', teamId: 'c'),
          createdTeam: Team(id: 'c', name: 'C'),
        ),
      );
      await send(const UndoRosterChangeEvent());
      expect(game().teams['a']!.name, 'A');
      expect(game().teams['c']?.name, 'C');
      expect(game().players['p4']!.teamId, 'c');
      expect(game().poker!.chips['c'], 50);
    });

    test('undoing a new team keeps what the others did since', () async {
      await start(chips: 50);
      await send(const StartRoundEvent('q'));
      await send(const CreateTeamEvent('Neu', teamId: 'n'));
      await send(
        const PlacePokerWagerEvent(playerId: 'p3', questionId: 'q', wager: 20),
      );
      await send(const UndoRosterChangeEvent());
      expect(game().teams, isNot(contains('n')));
      expect(game().poker!.chips, {'a': 50, 'b': 30});
      expect(game().poker!.wagers, {'b': 20});
    });
  });

  group('nobody waits for a player who is gone', () {
    test('merging the last missing player closes the answers', () async {
      await start(mode: const SoloMode(), teams: false);
      await send(const StartRoundEvent('q'));
      await send(answer('p1'));
      await send(answer('p2'));
      await send(const PlayerLeftEvent('p3'));
      expect(game().round.status, RoundStatus.acceptingAnswers);
      await send(
        const MergePlayersEvent(sourcePlayerId: 'p3', targetPlayerId: 'p1'),
      );
      expect(game().round.status, RoundStatus.revealed);
    });

    test('moving the last missing player into an answered team', () async {
      await start();
      await send(const StartRoundEvent('q'));
      await send(answer('p1'));
      expect(game().round.status, RoundStatus.acceptingAnswers);
      await send(const AssignTeamEvent(playerId: 'p3', teamId: 'a'));
      expect(game().round.status, RoundStatus.revealed);
    });

    test('merging the last missing player closes the captions', () async {
      await start(mode: const SoloMode(), teams: false, meme: party());
      await send(const StartMemeRoundEvent());
      await handIn('p1');
      await handIn('p2');
      await send(const PlayerLeftEvent('p3'));
      await send(
        const MergePlayersEvent(sourcePlayerId: 'p3', targetPlayerId: 'p1'),
      );
      expect(game().meme!.phase, MemePhase.voting);
    });
  });

  test('a reset keeps the settings of the host and the lobby', () async {
    await start();
    await send(const SetChatSettingsEvent(enabled: false));
    await send(const SetTvSoundsEvent(false));
    await send(const SetTvRoomCodeEvent(true));
    await send(const SetLookStyleEvent(LookStyle.arcade));
    await send(const SetTeamPolicyEvent(allowTeamRename: false));
    await send(const MutePlayerEvent('p1', muted: true));
    await send(const SetVerbalAnswersEvent(true));
    await send(const ResetGameEvent());
    expect(game().chatEnabled, isFalse);
    expect(game().tvSounds, isFalse);
    expect(game().tvRoomCode, isTrue);
    expect(game().lookStyle, LookStyle.arcade);
    expect(game().allowTeamRename, isFalse);
    expect(game().mutedPlayerIds, {'p1'});
    expect(game().verbalAnswers, isTrue);
  });

  group('Meme-Party clock', () {
    test('the voting switch does not touch the caption clock', () async {
      await start(mode: const SoloMode(), teams: false, meme: party());
      await send(const StartMemeRoundEvent());
      final deadline = game().meme!.deadlineMicros;
      await clock.advance(const Duration(seconds: 30));
      await send(const SetMemeManualVotingEvent(true));
      expect(game().meme!.deadlineMicros, deadline);
    });

    test('a finished party does not go on', () async {
      await start(mode: const SoloMode(), teams: false, meme: party());
      await send(const StartMemeRoundEvent());
      await send(const FinishQuizEvent(early: true));
      expect(game().isFinished, isTrue);
      final scores = game().scores;
      await clock.advance(const Duration(minutes: 10));
      expect(game().meme!.phase, MemePhase.finished);
      expect(game().scores, scores);
    });

    test('a party played to its last round counts for the lobby', () async {
      await start(mode: const SoloMode(), teams: false, meme: party());
      final before = game();
      final after = before.copyWith(
        meme: before.meme!.copyWith(phase: MemePhase.finished),
      );
      expect(LobbyCarry.after(before, quizName: 'P').totals.games, isEmpty);
      expect(LobbyCarry.after(after, quizName: 'P').totals.games, ['P']);
      expect(
        quizmoEvents(before, after).map((event) => event.type),
        contains('quizmo_game_over'),
      );
      expect(quizmoGameLeft(after), isFalse);
    });

    test('a recovered party has the time it had left', () async {
      await start(mode: const SoloMode(), teams: false, meme: party());
      await send(const StartMemeRoundEvent());
      await clock.advance(const Duration(seconds: 20));
      await send(const PauseForRecoveryEvent());
      await clock.advance(const Duration(hours: 1));
      await send(const ResumeRecoveredGameEvent(RecoveryTimerPolicy.savedTime));
      expect(game().meme!.phase, MemePhase.writing);
      await clock.advance(const Duration(seconds: 39));
      expect(game().meme!.phase, MemePhase.writing);
      await clock.advance(const Duration(seconds: 2));
      expect(game().meme!.phase, MemePhase.voting);
    });
  });

  group('autopilot', () {
    const settings = AutopilotSettings(
      pauseBeforeQuestion: Duration(seconds: 2),
      pauseAfterReveal: Duration(seconds: 60),
    );

    test('confirms what the picking team chose on the board', () async {
      await start(questions: const [_soft, _open], board: _board);
      engine.autopilot.start(settings);
      await send(const SelectJeopardyCellEvent('q', playerId: 'p1'));
      expect(game().jeopardy!.pendingPickQuestionId, 'q');
      await clock.advance(const Duration(seconds: 10));
      expect(game().round.question?.id, 'q');
    });

    test('lets the others steal after a soft time limit', () async {
      await start(questions: const [_soft, _open], board: _board);
      await send(const StartRoundEvent('soft'));
      engine.autopilot.start(settings);
      await clock.advance(const Duration(seconds: 12));
      expect(game().jeopardy!.isStealRound, isTrue);
      expect(game().round.status, RoundStatus.acceptingAnswers);
    });

    test('a pause is not started over by every little change', () async {
      await start(questions: const [_open, _soft]);
      await send(const StartRoundEvent('q'));
      await send(const RevealRoundEvent());
      engine.autopilot.start(settings);
      for (var i = 0; i < 3; i++) {
        await clock.advance(const Duration(seconds: 19));
        await send(PlayerJoinedEvent(Player(id: 'x$i', name: 'x$i')));
      }
      await clock.advance(const Duration(seconds: 4));
      expect(game().round.question?.id, 'soft');
    });

    test('shows the slides at the end before it finishes', () async {
      await start(
        slides: const [InfoSlide(id: 'end', title: 'Danke')],
      );
      await send(const StartRoundEvent('q'));
      await send(const RevealRoundEvent());
      engine.autopilot.start(settings);
      await clock.advance(const Duration(seconds: 61));
      expect(game().activeSlide?.id, 'end');
      expect(game().isFinished, isFalse);
      await clock.advance(const Duration(seconds: 3));
      expect(game().isFinished, isTrue);
    });
  });
}
