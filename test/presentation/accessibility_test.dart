/// Keyboard and screen reader paths found in the accessibility audit (#12,
/// docs/accessibility-audit.md).
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/common/buzzer_button.dart';
import 'package:quizmo/presentation/player/questions/multiple_choice_question_view.dart';

void main() {
  testWidgets('the buzzer works with the keyboard and a screen reader', (
    tester,
  ) async {
    var presses = 0;
    final semantics = tester.ensureSemantics();
    Future<void> pump(BuzzerMode mode) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox.square(
              dimension: 240,
              child: BuzzerButton(
                mode: mode,
                hint: mode == BuzzerMode.locked ? 'Buzzer closed' : null,
                onPressed: () => presses++,
              ),
            ),
          ),
        ),
      ),
    );
    await pump(BuzzerMode.ready);
    // Tab to the buzzer, then Space.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(presses, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(presses, 2);
    // The screen reader action presses as well.
    tester.semantics.tap(find.semantics.byLabel(RegExp('^BUZZ')));
    expect(presses, 3);
    // Locked: no press, and the state is read out.
    await pump(BuzzerMode.locked);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(presses, 3);
    final locked = tester.getSemantics(find.byType(BuzzerButton));
    expect(locked.label, startsWith('BUZZ'));
    expect(locked.value, 'Buzzer closed');
    semantics.dispose();
  });

  testWidgets('a multiple choice option tells a screen reader it is chosen', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MultipleChoiceQuestionView(
            question: const MultipleChoiceQuestion(
              id: 'q',
              prompt: '?',
              options: [
                AnswerOption(id: 'a', label: 'Alpha'),
                AnswerOption(id: 'b', label: 'Beta'),
              ],
            ),
            selectedOptionId: 'a',
            status: RoundStatus.acceptingAnswers,
            onSelect: (_) {},
          ),
        ),
      ),
    );
    final alpha = find.ancestor(
      of: find.text('Alpha'),
      matching: find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.selected != null,
      ),
    );
    expect(tester.widget<Semantics>(alpha.first).properties.selected, isTrue);
    semantics.dispose();
  });
}
