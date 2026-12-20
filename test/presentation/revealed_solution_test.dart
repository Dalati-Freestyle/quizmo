import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/presentation/common/revealed_solution.dart';

void main() {
  test('accuracies map to verdicts', () {
    expect(AnswerVerdict.of(null), AnswerVerdict.open);
    expect(AnswerVerdict.of(1), AnswerVerdict.correct);
    expect(AnswerVerdict.of(0.5), AnswerVerdict.partial);
    expect(AnswerVerdict.of(0), AnswerVerdict.wrong);
  });

  testWidgets('the solution stands apart and verdicts are not only colour', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              RevealedSolution(label: 'Berlin'),
              RevealedAnswerRow(
                name: 'Ada',
                answer: 'Berlin',
                verdict: AnswerVerdict.correct,
                own: true,
              ),
              RevealedAnswerRow(
                name: 'Bob',
                answer: 'Paris',
                verdict: AnswerVerdict.wrong,
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Lösung'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsNWidgets(2));
    expect(find.byIcon(Icons.cancel), findsOneWidget);
    expect(find.byTooltip('Falsch'), findsOneWidget);
    expect(find.bySemanticsLabel('Lösung: Berlin'), findsOneWidget);
    expect(find.bySemanticsLabel('Bob, Paris, Falsch'), findsOneWidget);
    semantics.dispose();
  });
}
