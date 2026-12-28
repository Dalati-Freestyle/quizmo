/// The dialog "Teams auslosen" (#166).
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/quizmaster/team_draw_dialog.dart';

void main() {
  testWidgets('choose, leave somebody out, shuffle, take', (tester) async {
    tester.view.physicalSize = const Size(360, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final game = GameState(
      teams: const {'a': Team(id: 'a', name: 'Team 1')},
      players: {
        for (var i = 1; i <= 5; i++) 'p$i': Player(id: 'p$i', name: 'P$i'),
      },
      lobbyTotals: const LobbyTotals(
        games: ['Quiz'],
        playerPoints: {'p1': 5, 'p2': 4},
      ),
    );
    DrawTeamsEvent? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await showDialog<DrawTeamsEvent>(
              context: context,
              builder: (_) =>
                  TeamDrawDialog(game: game, random: math.Random(1)),
            ),
            child: const Text('los'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('los'));
    await tester.pumpAndSettle();
    Future<void> tap(String key) async {
      final finder = find.byKey(ValueKey(key));
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    expect(find.byKey(const ValueKey('draw-balanced')), findsOneWidget);
    await tap('draw-more');
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('draw-number'))).data,
      '3',
    );
    await tap('draw-players');
    await tap('draw-player-p5');
    expect(find.textContaining('(4 von 5)'), findsOneWidget);
    // Keeping "Team 1" leaves its name out for the new ones.
    await tap('draw-keep');
    await tap('draw-shuffle');
    await tap('draw-apply');
    expect(result!.keepTeams, isTrue);
    expect(result!.teams.map((team) => team.teamId), ['a', null, null]);
    expect(result!.teams.map((team) => team.name), [
      'Team 1',
      'Team 2',
      'Team 3',
    ]);
    expect(result!.teams.map((team) => team.colorValue).toSet(), hasLength(3));
    expect(
      result!.teams.expand((team) => team.playerIds),
      unorderedEquals(['p1', 'p2', 'p3', 'p4']),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('too few players cannot be drawn', (tester) async {
    const game = GameState(
      players: {'p1': Player(id: 'p1', name: 'P1')},
    );
    await tester.pumpWidget(
      const MaterialApp(home: TeamDrawDialog(game: game)),
    );
    expect(find.byKey(const ValueKey('draw-impossible')), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('draw-apply')))
          .onPressed,
      isNull,
    );
  });
}
