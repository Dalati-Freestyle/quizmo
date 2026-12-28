/// Who plays along, on the player device (#142): hidden by default, shown
/// on request, grouped by team, online state not by colour alone.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/player/player_roster.dart';

void main() {
  const game = GameState(
    teams: {
      'red': Team(id: 'red', name: 'Rot'),
      'blue': Team(id: 'blue', name: 'Blau'),
    },
    players: {
      'a': Player(id: 'a', name: 'Ada', teamId: 'red', isConnected: true),
      'b': Player(id: 'b', name: 'Bob', teamId: 'blue', isConnected: true),
      'c': Player(id: 'c', name: 'Cleo', teamId: 'blue', isConnected: false),
    },
  );

  testWidgets('hidden until asked for, then grouped by team', (tester) async {
    final settings = PlayerRosterSettings(initial: false);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlayerRoster(game: game, playerId: 'a', settings: settings),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('player-roster')), findsNothing);
    expect(find.text('2 von 3 Mitspielenden online'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('player-roster-toggle')));
    await tester.pump();
    expect(settings.visible.value, isTrue);
    expect(find.byKey(const ValueKey('player-roster')), findsOneWidget);
    expect(find.text('Rot'), findsOneWidget);
    expect(find.text('Blau'), findsOneWidget);
    expect(find.text('Ada (du)'), findsOneWidget);
    expect(find.bySemanticsLabel('Cleo, nicht verbunden'), findsOneWidget);
    expect(find.bySemanticsLabel('Bob, online'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('player-roster-toggle')));
    await tester.pump();
    expect(find.byKey(const ValueKey('player-roster')), findsNothing);
  });

  testWidgets('the app bar button opens the list in the column', (
    tester,
  ) async {
    final settings = PlayerRosterSettings(initial: false);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            actions: [PlayerRosterButton(game: game, settings: settings)],
          ),
          body: PlayerRoster(
            game: game,
            playerId: 'a',
            settings: settings,
            inlineToggle: false,
          ),
        ),
      ),
    );
    // Hidden, the column takes no room at all.
    expect(tester.getSize(find.byType(PlayerRoster)).height, 0);
    await tester.tap(find.byKey(const ValueKey('player-roster-toggle')));
    await tester.pump();
    expect(find.byKey(const ValueKey('player-roster')), findsOneWidget);
    expect(find.text('Ada (du)'), findsOneWidget);
  });
}
