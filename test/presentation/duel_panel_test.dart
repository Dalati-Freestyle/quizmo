/// The duel on phones, TV and host (#234).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/common/buzzer_button.dart';
import 'package:quizmo/presentation/common/duel_panel.dart';
import 'package:quizmo/presentation/common/host_clock.dart';
import 'package:quizmo/presentation/player/questions/buzzer_question_view.dart';

void main() {
  var now = 0;
  const players = {
    'a': Player(id: 'a', name: 'Ada'),
    'b': Player(id: 'b', name: 'Ben'),
    'c': Player(id: 'c', name: 'Cem'),
  };

  Future<void> show(
    WidgetTester tester,
    BuzzerDuel duel, {
    String? playerId,
    bool large = false,
    VoidCallback? onBuzz,
  }) {
    final round = RoundState(
      question: const BuzzerQuestion(id: 'q', prompt: '?'),
      status: RoundStatus.locked,
      startedAtHostMicros: 0,
      activePlayerId: duel.winnerId,
      duel: duel,
    );
    return tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HostClock(
            nowMicros: () => now,
            child: SingleChildScrollView(
              child: Column(
                children: [
                  DuelPanel(
                    game: GameState(players: players, round: round),
                    playerId: playerId,
                    large: large,
                  ),
                  if (playerId != null)
                    SizedBox.square(
                      dimension: 200,
                      child: BuzzerPad(
                        round: round,
                        playerId: playerId,
                        hasBuzzed: true,
                        onBuzz: onBuzz ?? () {},
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  const running = BuzzerDuel(
    playerIds: ['a', 'b'],
    signal: WarmupState(run: 1, signalAtMicros: 5000000),
  );

  testWidgets('a duelist waits for the signal and presses', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    now = 4000000;
    var presses = 0;
    await show(tester, running, playerId: 'a', onBuzz: () => presses++);
    expect(find.text('Duell: Ada gegen Ben'), findsOneWidget);
    expect(find.byKey(const ValueKey('duel-signal-waiting')), findsOneWidget);
    expect(find.text('Jetzt!'), findsNothing);
    now = 5000000;
    await tester.pump(const Duration(seconds: 1));
    // In the panel and on the buzzer.
    expect(find.text('Jetzt!'), findsNWidgets(2));
    await tester.tap(find.byType(BuzzerButton));
    expect(presses, 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the others watch with a locked buzzer', (tester) async {
    now = 4000000;
    await show(tester, running, playerId: 'c');
    expect(
      find.text('Gleichzeitig gedrückt! Alle anderen schauen zu.'),
      findsOneWidget,
    );
    expect(
      tester.widget<BuzzerButton>(find.byType(BuzzerButton)).mode,
      BuzzerMode.locked,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('TV and host name the winner', (tester) async {
    BuzzerDuel decided({required bool byLot}) => BuzzerDuel(
      playerIds: running.playerIds,
      signal: running.signal,
      placed: const ['b', 'a'],
      winnerId: 'b',
      byLot: byLot,
    );
    await show(tester, decided(byLot: false), large: true);
    expect(find.text('Ben gewinnt das Duell'), findsOneWidget);
    await show(tester, decided(byLot: true));
    expect(find.text('Das Los entscheidet: Ben ist dran'), findsOneWidget);
  });
}
