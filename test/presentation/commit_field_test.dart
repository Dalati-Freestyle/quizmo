/// Number fields of the host apply when they are left, not only with enter.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quizmo/presentation/common/commit_field.dart';

void main() {
  final applied = <int>[];
  Future<void> show(WidgetTester tester) {
    applied.clear();
    return tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              CommitField(
                initialValue: '5',
                decoration: const InputDecoration(labelText: 'Runden'),
                onCommit: (text) {
                  final value = int.tryParse(text);
                  if (value == null) return false;
                  applied.add(value);
                  return true;
                },
              ),
              const SizedBox(height: 200),
              const Text('daneben'),
            ],
          ),
        ),
      ),
    );
  }

  testWidgets('leaving the field applies the number once', (tester) async {
    await show(tester);
    await tester.enterText(find.byType(TextField), '12');
    expect(applied, isEmpty, reason: 'not while typing');
    await tester.tap(find.text('daneben'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(applied, [12]);
  });

  testWidgets('enter applies it, leaving afterwards does not again', (
    tester,
  ) async {
    await show(tester);
    await tester.enterText(find.byType(TextField), '7');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.tap(find.text('daneben'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(applied, [7]);
  });

  testWidgets('no number: the value in force comes back', (tester) async {
    await show(tester);
    await tester.enterText(find.byType(TextField), 'viele');
    await tester.tap(find.text('daneben'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(applied, isEmpty);
    expect(find.text('5'), findsOneWidget);
  });
}
