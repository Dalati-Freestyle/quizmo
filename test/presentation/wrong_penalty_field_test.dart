import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/quizmaster/editor/wrong_penalty_field.dart';

void main() {
  testWidgets('kind and value of the penalty can be chosen', (tester) async {
    WrongPenalty? penalty;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => WrongPenaltyField(
              penalty: penalty,
              onChanged: (value) => setState(() => penalty = value),
            ),
          ),
        ),
      ),
    );
    expect(find.byType(TextFormField), findsNothing);

    // The last entry is the share of the own total.
    await tester.tap(find.byKey(const ValueKey('wrong-penalty-kind')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byWidgetPredicate((w) => w is DropdownMenuItem).last,
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();
    expect(penalty, const TotalSharePenalty(10));
    await tester.enterText(find.byType(TextFormField), '25');
    expect(penalty, const TotalSharePenalty(25));
    await tester.enterText(find.byType(TextFormField), '');
    expect(penalty!.validationErrors, isNotEmpty);
  });
}
