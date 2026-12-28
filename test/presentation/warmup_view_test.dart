/// The views of the reaction game (#174).
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/common/host_clock.dart';
import 'package:quizmo/presentation/common/warmup_view.dart';

const _signal = 5000000;

void main() {
  const players = {
    'a': Player(id: 'a', name: 'Ada'),
    'b': Player(id: 'b', name: 'Ben'),
  };
  var now = 0;

  Widget app(Widget child) => MaterialApp(
    home: Scaffold(
      body: HostClock(nowMicros: () => now, child: child),
    ),
  );

  testWidgets('the signal changes word and icon on the host clock', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(340, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    now = 4000000;
    var presses = 0;
    Future<void> show(WarmupState warmup) => tester.pumpWidget(
      app(
        SingleChildScrollView(
          child: WarmupPlayerView(
            game: GameState(players: players, warmup: warmup),
            playerId: 'a',
            onPress: () => presses++,
          ),
        ),
      ),
    );
    await show(const WarmupState(run: 1, signalAtMicros: _signal));
    expect(find.text('Warte auf das Signal …'), findsOneWidget);
    // A press before the signal goes out as well: it is a false start.
    await tester.press(find.byKey(const ValueKey('warmup-buzzer')));
    expect(presses, 1);
    now = _signal;
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Jetzt!'), findsOneWidget);
    expect(find.byIcon(Icons.bolt), findsWidgets);
    now = _signal + 3000000;
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Dieser Durchgang ist vorbei.'), findsOneWidget);
    await show(
      const WarmupState(
        run: 1,
        signalAtMicros: _signal,
        times: {'a': 312000},
        best: {'a': 312000, 'b': 250000},
      ),
    );
    expect(find.text('Deine Zeit: 0.312 s'), findsOneWidget);
    expect(find.text('Ada (Du)'), findsOneWidget);
    expect(find.text('2.'), findsOneWidget);
    await show(
      const WarmupState(run: 1, signalAtMicros: _signal, falseStarts: {'a'}),
    );
    expect(find.textContaining('Zu früh!'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the TV shows signal and board', (tester) async {
    now = _signal + 1;
    await tester.pumpWidget(
      app(
        const FittedBox(
          child: SizedBox(
            width: 1792,
            height: 900,
            child: WarmupTvStage(
              game: GameState(
                players: players,
                warmup: WarmupState(
                  run: 2,
                  signalAtMicros: _signal,
                  best: {'b': 250000},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Jetzt!'), findsOneWidget);
    expect(find.text('0.250 s'), findsOneWidget);
    now = _signal + 3000000;
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Geschafft!'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
