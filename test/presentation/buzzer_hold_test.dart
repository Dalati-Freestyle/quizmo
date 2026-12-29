/// Phone and TV while the buzzer is held for its shared release (#231).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/common/buzzer_button.dart';
import 'package:quizmo/presentation/common/host_clock.dart';
import 'package:quizmo/presentation/common/tv_instruction.dart';
import 'package:quizmo/presentation/player/questions/buzzer_question_view.dart';

void main() {
  testWidgets('the buzzer is locked until the moment comes, everywhere', (
    tester,
  ) async {
    var now = 0;
    var presses = 0;
    Future<void> show(BuzzerRelease release) {
      final round = RoundState(
        question: const BuzzerQuestion(id: 'q', prompt: '?'),
        status: RoundStatus.acceptingAnswers,
        startedAtHostMicros: 0,
        release: release,
      );
      return tester.pumpWidget(
        MaterialApp(
          home: HostClock(
            nowMicros: () => now,
            child: Scaffold(
              body: Column(
                children: [
                  SizedBox.square(
                    dimension: 260,
                    child: BuzzerPad(
                      round: round,
                      playerId: 'a',
                      hasBuzzed: false,
                      onBuzz: () => presses++,
                    ),
                  ),
                  TvInstructionLine(game: GameState(round: round)),
                ],
              ),
            ),
          ),
        ),
      );
    }

    BuzzerMode mode() =>
        tester.widget<BuzzerButton>(find.byType(BuzzerButton)).mode;

    await show(const BuzzerRelease(run: 1));
    expect(mode(), BuzzerMode.locked);
    expect(find.text("Gleich geht's los"), findsNWidgets(2));
    await tester.tap(find.byType(BuzzerButton));
    expect(presses, 0);

    await show(const BuzzerRelease(run: 1, opensAtMicros: 1500000));
    expect(mode(), BuzzerMode.locked);
    now = 1500000;
    await tester.pump(const Duration(milliseconds: 1500));
    expect(mode(), BuzzerMode.ready);
    expect(find.text("Gleich geht's los"), findsNothing);
    await tester.tap(find.byType(BuzzerButton));
    expect(presses, 1);
    await tester.pumpWidget(const SizedBox());
  });
}
