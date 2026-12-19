/// Drawing teams (#166): sizes, balance, and taking a draw into the game.
library;

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/engine/team_draw.dart';
import 'package:quizmo/core/models/models.dart';

void main() {
  group('drawTeams', () {
    test('everybody once, sizes differ by one at most', () {
      for (var players = 2; players <= 17; players++) {
        for (var count = 2; count <= players; count++) {
          final ids = [for (var i = 0; i < players; i++) 'p$i'];
          final teams = drawTeams(ids, count, random: math.Random(players));
          expect(teams, hasLength(count));
          expect(teams.expand((team) => team).toSet(), ids.toSet());
          final sizes = teams.map((team) => team.length).toList()..sort();
          expect(sizes.last - sizes.first, lessThanOrEqualTo(1));
        }
      }
    });

    test('the same seed draws the same teams, another one others', () {
      final ids = [for (var i = 0; i < 12; i++) 'p$i'];
      List<List<String>> draw(int seed) =>
          drawTeams(ids, 3, random: math.Random(seed));
      expect(draw(5), draw(5));
      expect(draw(5), isNot(draw(6)));
    });

    test('balanced: the strong ones are spread', () {
      final strength = {for (var i = 0; i < 12; i++) 'p$i': i * 10};
      for (var seed = 0; seed < 20; seed++) {
        final teams = drawTeams(
          strength.keys,
          3,
          random: math.Random(seed),
          strength: strength,
        );
        final sums = [
          for (final team in teams)
            team.fold(0, (sum, id) => sum + strength[id]!),
        ];
        // Back and forth, every team gets the same here.
        expect(sums.toSet(), {220});
        for (final best in ['p11', 'p10', 'p9']) {
          expect(
            teams.where((team) => team.contains(best)).single,
            hasLength(4),
          );
        }
        expect(
          teams.map((team) => team.where({'p11', 'p10', 'p9'}.contains).length),
          everyElement(1),
        );
      }
    });

    test('players per team', () {
      expect(teamCountFor(10, 3), 4);
      expect(teamCountFor(9, 3), 3);
      expect(teamCountFor(0, 3), 0);
    });
  });

  group('in the game', () {
    late QuizEngineBloc engine;
    GameState game() => engine.state.game;
    Future<void> send(QuizEngineEvent event) async {
      engine.add(event);
      await pumpEventQueue();
    }

    Future<void> start({int? chips}) async {
      engine = QuizEngineBloc(
        questionBank: const [
          TrueFalseQuestion(id: 'q', prompt: '?', correctAnswer: true),
        ],
        mode: const TeamMode(),
        pokerStartingChips: chips,
        teams: const {
          'a': Team(id: 'a', name: 'Alpha'),
          'b': Team(id: 'b', name: 'Beta'),
        },
      );
      addTearDown(engine.close);
      for (final (id, team) in [
        ('p1', 'a'),
        ('p2', 'a'),
        ('p3', 'b'),
        ('p4', null),
      ]) {
        await send(
          PlayerJoinedEvent(
            Player(
              id: id,
              name: id,
              teamId: team ?? (chips == null ? null : 'b'),
            ),
          ),
        );
      }
    }

    String? teamOf(String id) => game().players[id]!.teamId;

    const into = DrawTeamsEvent([
      DrawnTeam(
        teamId: 'a',
        name: 'Alpha',
        colorValue: 1,
        playerIds: ['p3', 'p4', 'gone'],
      ),
      DrawnTeam(name: 'Neu', colorValue: 2, playerIds: ['p1', 'p2']),
    ]);

    test('keeps teams, adds new ones, is one undo step', () async {
      await start();
      final before = game();
      await send(into);
      expect(teamOf('p3'), 'a');
      expect(teamOf('p4'), 'a');
      final fresh = game().teams.values.singleWhere((t) => t.name == 'Neu');
      expect(teamOf('p1'), fresh.id);
      expect(game().teams.keys, containsAll(['a', 'b', fresh.id]));
      expect(engine.undoableRosterChange!.kind, RosterChangeKind.teamsDrawn);
      await send(const UndoRosterChangeEvent());
      expect(game().teams, before.teams);
      expect(game().players, before.players);
      expect(game().rosterLog, before.rosterLog);
    });

    test('new teams only: the old ones go, unless somebody stays in', () async {
      await start();
      await send(
        const DrawTeamsEvent([
          DrawnTeam(name: 'Eins', colorValue: 1, playerIds: ['p1', 'p4']),
          DrawnTeam(name: 'Zwei', colorValue: 2, playerIds: ['p2']),
        ], keepTeams: false),
      );
      // p3 was left out and keeps Beta.
      expect(teamOf('p3'), 'b');
      expect(
        game().teams.values.map((team) => team.name),
        unorderedEquals(['Beta', 'Eins', 'Zwei']),
      );
      expect(game().finalTeamName('a'), 'Alpha');
    });

    test('poker: new teams start with the starting chips', () async {
      await start(chips: 100);
      await send(into);
      final fresh = game().teams.values.singleWhere((t) => t.name == 'Neu');
      expect(game().poker!.chips, {'a': 100, 'b': 100, fresh.id: 100});
    });

    test('refused while a question runs and for broken draws', () async {
      await start();
      await send(
        const DrawTeamsEvent([
          DrawnTeam(name: 'X', colorValue: 1, playerIds: ['p1']),
          DrawnTeam(name: 'Y', colorValue: 2, playerIds: ['p1']),
        ]),
      );
      expect(teamOf('p1'), 'a');
      await send(const StartRoundEvent('q'));
      await send(into);
      expect(teamOf('p1'), 'a');
      expect(engine.state.notice, contains('zwischen den Fragen auslosen'));
    });
  });
}
