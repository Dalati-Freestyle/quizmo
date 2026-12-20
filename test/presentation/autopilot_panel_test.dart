/// The autopilot's pauses are typed as numbers (#225).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/presentation/quizmaster/autopilot_panel.dart';

void main() {
  testWidgets('a pause applies when it is complete, a wrong one never', (
    tester,
  ) async {
    final engine = QuizEngineBloc();
    addTearDown(engine.close);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: AutopilotPanel(engine: engine)),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('autopilot')));
    await tester.pumpAndSettle();
    expect(find.byType(Slider), findsNothing);
    Duration pause() => engine.autopilot.settings.pauseBeforeQuestion;
    final field = find.byKey(const ValueKey('autopilot-pause-before'));

    await tester.enterText(field, '250');
    expect(pause(), const Duration(seconds: 6));
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(pause(), const Duration(seconds: 250));

    // Leaving the field is enough.
    await tester.enterText(field, '45');
    FocusManager.instance.primaryFocus!.unfocus();
    await tester.pumpAndSettle();
    expect(pause(), const Duration(seconds: 45));

    await tester.enterText(field, '0');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(pause(), const Duration(seconds: 45));
    expect(
      tester
          .widget<TextField>(
            find.descendant(of: field, matching: find.byType(TextField)),
          )
          .decoration!
          .errorText,
      isNotNull,
    );
  });
}
