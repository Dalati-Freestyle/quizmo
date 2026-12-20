import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/player/questions/new_question_views.dart';

void main() {
  testWidgets('matching allows replacing a complete assignment', (
    tester,
  ) async {
    Map<String, String>? answer;
    const question = MatchingQuestion(
      id: 'q',
      prompt: '?',
      leftItems: [
        AnswerOption(id: 'a', label: 'A'),
        AnswerOption(id: 'b', label: 'B'),
      ],
      rightItems: [
        AnswerOption(id: 'x', label: 'X'),
        AnswerOption(id: 'y', label: 'Y'),
      ],
    );
    // The rows follow the mixed order every device shows.
    final a = question.displayLeftItems.indexWhere((i) => i.id == 'a');
    final b = 1 - a;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MatchingQuestionView(
            question: question,
            enabled: true,
            onSubmit: (v) => answer = v,
          ),
        ),
      ),
    );
    Future<void> choose(int index, String label) async {
      await tester.tap(find.byType(OutlinedButton).at(index));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    await choose(a, 'X');
    await tester.tap(find.byType(OutlinedButton).at(b));
    await tester.pumpAndSettle();
    final remaining = tester
        .widgetList<ListTile>(find.byType(ListTile))
        .toList();
    expect((remaining[1].title as Text).data, 'Y');
    expect((remaining.last.title as Text).data, 'X');
    expect(remaining.last.enabled, isFalse);
    Navigator.of(tester.element(find.byType(ListTile).first)).pop();
    await tester.pumpAndSettle();
    await choose(b, 'Y');
    await choose(b, 'Auswahl löschen');
    await choose(a, 'Y');
    await choose(b, 'X');
    await tester.tap(find.text('Zuordnung senden'));
    expect(answer, {'a': 'y', 'b': 'x'});
  });
  testWidgets('short answer submits trimmed text', (tester) async {
    String? answer;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ShortAnswerQuestionView(
            question: const ShortAnswerQuestion(id: 'q', prompt: '?'),
            enabled: true,
            onSubmit: (v) => answer = v,
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), ' Berlin ');
    await tester.pump();
    await tester.tap(find.text('Antwort senden'));
    expect(answer, 'Berlin');
  });
  testWidgets('ordering buttons change the submitted permutation', (
    tester,
  ) async {
    List<String>? answer;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OrderingQuestionView(
            question: const OrderingQuestion(
              id: 'q',
              prompt: '?',
              items: [
                AnswerOption(id: 'a', label: 'A'),
                AnswerOption(id: 'b', label: 'B'),
              ],
            ),
            enabled: true,
            onSubmit: (v) => answer = v,
          ),
        ),
      ),
    );
    await tester.tap(find.text('Reihenfolge senden'));
    final initial = [...answer!];
    await tester.tap(find.byIcon(Icons.arrow_downward).first);
    await tester.pump();
    await tester.tap(find.text('Reihenfolge senden'));
    expect(answer, initial.reversed.toList());
  });
  testWidgets('estimation rejects NaN and supports decimal comma', (
    tester,
  ) async {
    double? answer;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EstimationQuestionView(
            question: const EstimationQuestion(id: 'q', prompt: '?'),
            enabled: true,
            onSubmit: (v) => answer = v,
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'NaN');
    await tester.pump();
    await tester.tap(find.text('Schätzung senden'));
    expect(answer, isNull);
    await tester.enterText(find.byType(TextField), '12,5');
    await tester.pump();
    await tester.tap(find.text('Schätzung senden'));
    expect(answer, 12.5);
  });

  testWidgets('a time estimation takes mm:ss and explains mistakes', (
    tester,
  ) async {
    double? answer;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EstimationQuestionView(
            question: const EstimationQuestion(
              id: 'q',
              prompt: '?',
              valueFormat: EstimationValueFormat.minutesSeconds,
            ),
            enabled: true,
            onSubmit: (v) => answer = v,
          ),
        ),
      ),
    );
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.keyboardType, TextInputType.datetime);
    expect(field.decoration!.hintText, 'mm:ss');
    await tester.enterText(find.byType(TextField), '33:75');
    await tester.pump();
    expect(
      find.text('Als mm:ss oder in Sekunden eingeben, z. B. 33:58.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Schätzung senden'));
    expect(answer, isNull);
    await tester.enterText(find.byType(TextField), '34:10');
    await tester.pump();
    expect(
      find.text('Als mm:ss oder in Sekunden eingeben, z. B. 33:58.'),
      findsNothing,
    );
    await tester.tap(find.text('Schätzung senden'));
    expect(answer, 2050);
    // A plain number counts as seconds and shows its time.
    await tester.enterText(find.byType(TextField), '2323');
    await tester.pump();
    expect(find.text('= 38:43'), findsOneWidget);
    await tester.tap(find.text('Schätzung senden'));
    expect(answer, 2323);
  });
}
