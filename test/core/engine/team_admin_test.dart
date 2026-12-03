/// Host administration of teams and players (#79).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/game_protocol_builder.dart';
import 'package:quizmo/core/data/session_checkpoint.dart';
import 'package:quizmo/core/data/session_report.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';

const _epoch = 1700000000000000;
const _question = MultipleChoiceQuestion(
  id: 'q',
  prompt: 'Question',
  options: [
    AnswerOption(id: 'a', label: 'A'),
    AnswerOption(id: 'b', label: 'B'),
  ],
  correctOptionId: 'a',
);
const _second = TrueFalseQuestion(id: 'q2', prompt: 'Second');
const _teams = {
  'a': Team(id: 'a', name: 'A'),
  'b': Team(id: 'b', name: 'B'),
  'c': Team(id: 'c', name: 'C'),
};

void main() {
  late QuizEngineBloc engine;

  Future<void> send(QuizEngineEvent event) async {
    engine.add(event);
    await pumpEventQueue();
  }

  Future<void> start({
    GameMode mode = const TeamMode(),
    int? chips,
    List<Joker> jokers = const [],
    JeopardyBoard? board,
  }) async {
    engine = QuizEngineBloc(
      questionBank: const [_question, _second],
      teams: _teams,
      mode: chips != null ? const TeamMode() : mode,
      pokerStartingChips: chips,
      jokers: jokers,
      jeopardyBoard: board,
      now: () => _epoch,
    );
    addTearDown(engine.close);
    for (final (id, team) in [('p1', 'a'), ('p2', 'a'), ('p3', 'b')]) {
      await send(PlayerJoinedEvent(Player(id: id, name: id, teamId: team)));
    }
    await send(const StartGameEvent());
  }

  Future<void> book(String playerId, int points) => send(
    CorrectScoreEvent(
      requestId: 'r-$playerId-$points',
      playerId: playerId,
      delta: points,
      reason: 'Test',
    ),
  );

  GameState game() => engine.state.game;

  void expectRecoverable([List<Joker> jokers = const []]) {
    final quiz = Quiz(
      id: 'quiz',
      name: 'Quiz',
      description: 'Fixture',
      category: 'Tests',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
      questions: const [_question, _second],
      teams: _teams.values.toList(),
      format: game().poker == null
          ? const StandardFormat()
          : PokerFormat(startingChips: game().poker!.startingChips),
      jokers: jokers,
    );
    SessionCheckpoint(
      sessionId: 'session-team-admin-1234',
      quiz: quiz,
      game: game(),
      savedAtMicros: _epoch,
      resumeTokenHashes: {for (final id in game().players.keys) id: 'a' * 64},
    ).validate();
  }

  group('names and colours', () {
    test(
      'the host renames teams and players regardless of the policy',
      () async {
        await start();
        await send(const SetTeamPolicyEvent(allowTeamRename: false));
        await send(const AdminRenameTeamEvent(teamId: 'a', name: '  Füchse '));
        await send(const RenamePlayerEvent(playerId: 'p3', name: 'Ada\u202E'));
        expect(game().teams['a']?.name, 'Füchse');
        expect(game().players['p3']?.name, 'Ada');
        expect(game().rosterLog.map((c) => c.kind), [
          RosterChangeKind.teamRenamed,
          RosterChangeKind.playerRenamed,
        ]);
        expect(game().rosterLog.every((c) => c.byHost), isTrue);
        // Invalid names change nothing.
        await send(const RenamePlayerEvent(playerId: 'p3', name: '\uFDFD'));
        await send(const AdminRenameTeamEvent(teamId: 'a', name: ''));
        expect(game().rosterLog, hasLength(2));
      },
    );

    test('a team gets another palette colour', () async {
      await start();
      await send(const RecolorTeamEvent(teamId: 'a', color: TeamColor.red));
      expect(game().teams['a']?.colorValue, TeamColor.red.argb);
      expect(game().rosterLog.single.kind, RosterChangeKind.teamRecolored);
    });
  });

  group('standard format', () {
    test('a new team is empty and has an unused colour', () async {
      await start();
      await send(const CreateTeamEvent('Neu', teamId: 'n'));
      expect(game().teams['n']?.name, 'Neu');
      final others = [
        for (final team in game().teams.values)
          if (team.id != 'n') team.colorValue,
      ];
      expect(others, isNot(contains(game().teams['n']!.colorValue)));
      expect(game().teamScores['n'] ?? 0, 0);
      expectRecoverable();
    });

    test('merging adds the points of both teams', () async {
      await start();
      await book('p1', 10);
      await book('p3', 4);
      await send(
        const CorrectScoreEvent(
          requestId: 'team',
          teamId: 'a',
          delta: 3,
          reason: 'Bonus',
        ),
      );
      expect(game().teamScores['a'], 13);
      await send(const MergeTeamsEvent(sourceTeamId: 'a', targetTeamId: 'b'));
      expect(game().teams.keys, isNot(contains('a')));
      expect(game().players['p1']?.teamId, 'b');
      expect(game().players['p2']?.teamId, 'b');
      expect(game().teamScores['b'], 17);
      expect(game().rosterLog.single.kind, RosterChangeKind.teamsMerged);
      expectRecoverable();
    });

    test('merging may keep only the points of the target', () async {
      await start();
      await book('p1', 10);
      await book('p3', 4);
      await send(
        const MergeTeamsEvent(
          sourceTeamId: 'a',
          targetTeamId: 'b',
          addScores: false,
        ),
      );
      expect(game().teamScores['b'], 4);
      expect(game().scores.scoreOf('p1'), 0);
      expectRecoverable();
    });

    test('removing a team moves its members and drops its points', () async {
      await start();
      await book('p1', 10);
      await send(const RemoveTeamEvent('a', moveToTeamId: 'c'));
      expect(game().teams.keys, ['b', 'c']);
      expect(game().players['p1']?.teamId, 'c');
      expect(game().teamScores['c'] ?? 0, 0);
      expectRecoverable();
      await send(const RemoveTeamEvent('c'));
      expect(game().players['p1']?.teamId, isNull);
      expectRecoverable();
    });

    test('teams change only between questions', () async {
      await start();
      await send(const StartRoundEvent('q'));
      await send(const MergeTeamsEvent(sourceTeamId: 'a', targetTeamId: 'b'));
      await send(const RemoveTeamEvent('c'));
      expect(game().teams.keys, ['a', 'b', 'c']);
      expect(engine.state.notice, contains('zwischen den Fragen'));
      // Renaming and creating stay possible.
      await send(const AdminRenameTeamEvent(teamId: 'c', name: 'Cee'));
      await send(const CreateTeamEvent('Neu', teamId: 'n'));
      expect(game().teams['c']?.name, 'Cee');
      expect(game().teams, contains('n'));
    });

    test('played questions keep their team in report and protocol', () async {
      await start();
      await send(const StartRoundEvent('q'));
      await send(
        const SubmitAnswerEvent(
          MultipleChoiceAnswer(
            playerId: 'p1',
            questionId: 'q',
            clientTimestampMicros: _epoch,
            clockOffsetMicros: 0,
            optionId: 'a',
          ),
        ),
      );
      await send(const RevealRoundEvent());
      await send(const AdminRenameTeamEvent(teamId: 'a', name: 'Alpha'));
      await send(const MergeTeamsEvent(sourceTeamId: 'a', targetTeamId: 'b'));
      final report = SessionReport.fromGame(game(), title: 'Quiz');
      final answer = report.answers.firstWhere((a) => a.playerId == 'p1');
      // The team that played the question is gone; its last name stays.
      expect(answer.team, 'Alpha');
      final protocol = buildGameProtocol(game(), title: 'Quiz');
      expect(protocol.questions.single.answers, isNotEmpty);
      expect(protocol.rosterChanges, hasLength(2));
      expect(report.toCsv(), contains('teamsMerged'));
    });
  });

  group('undo (#79)', () {
    test('a merge is taken back completely', () async {
      await start();
      await book('p1', 10);
      await book('p3', 4);
      final before = game();
      await send(const MergeTeamsEvent(sourceTeamId: 'a', targetTeamId: 'b'));
      expect(engine.undoableRosterChange?.kind, RosterChangeKind.teamsMerged);
      await send(const UndoRosterChangeEvent());
      expect(game().teams, before.teams);
      expect(game().players['p1']?.teamId, 'a');
      expect(game().teamScores, before.teamScores);
      expect(game().scores, before.scores);
      expect(game().rosterLog, isEmpty);
      expect(engine.undoableRosterChange, isNull);
      expect(engine.state.notice, 'Letzte Änderung zurückgenommen.');
      expectRecoverable();
    });

    test('a deleted poker team gets its chips back', () async {
      await start(chips: 50);
      await send(const RemoveTeamEvent('a', moveToTeamId: 'c'));
      await send(const UndoRosterChangeEvent());
      expect(game().poker!.chips, {'a': 50, 'b': 50, 'c': 50});
      expect(game().players['p2']?.teamId, 'a');
      expectRecoverable();
    });

    test('renames, colours and new teams can be undone', () async {
      await start();
      await send(const CreateTeamEvent('Neu', teamId: 'n'));
      await send(const UndoRosterChangeEvent());
      expect(game().teams, isNot(contains('n')));
      await send(const RenamePlayerEvent(playerId: 'p1', name: 'Ada'));
      await send(const UndoRosterChangeEvent());
      expect(game().players['p1']?.name, 'p1');
    });

    test('only the last change, and not once the game moved on', () async {
      await start();
      await send(const AdminRenameTeamEvent(teamId: 'a', name: 'Alpha'));
      await send(const StartRoundEvent('q'));
      expect(engine.undoableRosterChange, isNull);
      await send(const UndoRosterChangeEvent());
      expect(game().teams['a']?.name, 'Alpha');
      expect(engine.state.notice, contains('nicht mehr'));
    });
  });

  group('Pokerchips', () {
    test('a new team gets the starting chips', () async {
      await start(chips: 50);
      await send(const CreateTeamEvent('Neu', teamId: 'n'));
      expect(game().poker!.chips['n'], 50);
      expectRecoverable();
    });

    test('merging adds the chips and brings a team back', () async {
      await start(chips: 50);
      await send(
        const CorrectScoreEvent(
          requestId: 'out',
          teamId: 'b',
          delta: -50,
          reason: 'Test',
        ),
      );
      expect(game().poker!.eliminations, contains('b'));
      await send(const MergeTeamsEvent(sourceTeamId: 'a', targetTeamId: 'b'));
      expect(game().poker!.chips['b'], 50);
      expect(game().poker!.chips.keys, isNot(contains('a')));
      expect(game().poker!.eliminations, isNot(contains('b')));
      expectRecoverable();
    });

    test('merging without adding keeps the target chips', () async {
      await start(chips: 50);
      await send(
        const MergeTeamsEvent(
          sourceTeamId: 'a',
          targetTeamId: 'b',
          addScores: false,
        ),
      );
      expect(game().poker!.chips['b'], 50);
      expectRecoverable();
    });

    test('a team with members needs a new team for them', () async {
      await start(chips: 50);
      await send(const RemoveTeamEvent('a'));
      expect(game().teams, contains('a'));
      await send(const RemoveTeamEvent('a', moveToTeamId: 'c'));
      expect(game().players['p1']?.teamId, 'c');
      expect(game().poker!.chips.keys, ['b', 'c']);
      // An empty team can go without a target.
      await send(const RemoveTeamEvent('b', moveToTeamId: 'c'));
      await send(const CreateTeamEvent('Leer', teamId: 'e'));
      await send(const RemoveTeamEvent('e'));
      expect(game().teams.keys, ['c']);
      expectRecoverable();
    });

    test('nothing changes while the teams bet', () async {
      await start(chips: 50);
      await send(const StartRoundEvent('q'));
      expect(game().poker!.betting, isTrue);
      await send(const MergeTeamsEvent(sourceTeamId: 'a', targetTeamId: 'b'));
      expect(game().teams, contains('a'));
    });
  });

  test('a merged team keeps the higher joker use, never gains one', () async {
    const credit = CreditJoker(usesPerTeam: 2);
    await start(chips: 50, jokers: const [credit]);
    await send(const StartRoundEvent('q'));
    await send(UseJokerEvent(jokerId: credit.id, teamId: 'a'));
    await send(const OpenPokerAnswersEvent());
    await send(const RevealRoundEvent());
    expect(game().jokers!.used['a']?[credit.id], 1);
    await send(const MergeTeamsEvent(sourceTeamId: 'a', targetTeamId: 'b'));
    expect(game().jokers!.used.keys, ['b']);
    expect(game().jokers!.remainingFor('b', credit), 1);
    expectRecoverable(const [credit]);
  });

  test('Jeopardy: the turn passes on when the picking team goes', () async {
    await start(
      board: const JeopardyBoard(
        rowPoints: [100],
        categories: [
          JeopardyCategory(
            name: 'Cat',
            cells: [
              JeopardyCell(questionId: 'q'),
              JeopardyCell(questionId: 'q2'),
            ],
          ),
        ],
      ),
    );
    await send(const SetJeopardyTurnEvent('a'));
    expect(game().jeopardy!.currentTeamId, 'a');
    await send(const MergeTeamsEvent(sourceTeamId: 'a', targetTeamId: 'b'));
    expect(game().jeopardy!.currentTeamId, 'b');
    await send(const RemoveTeamEvent('b', moveToTeamId: 'c'));
    expect(game().jeopardy!.currentTeamId, 'c');
  });
}
