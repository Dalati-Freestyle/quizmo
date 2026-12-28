import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/self_paced_client.dart';
import 'package:quizmo/presentation/selfpaced/self_paced_results_view.dart';

void main() {
  testWidgets('leaderboard, solutions and every answer', (tester) async {
    final results = SelfPacedResults.fromJson({
      'title': 'Alone',
      'leaderboard': [
        {
          'name': 'Ben',
          'points': 20,
          'correct': 2,
          'answered': 2,
          'timeMs': 4200,
        },
        {
          'name': 'Lena',
          'points': 0,
          'correct': 0,
          'answered': 2,
          'timeMs': 9000,
        },
      ],
      'questions': [
        {
          'question': const ShortAnswerQuestion(
            id: 'q1',
            prompt: 'Capital of France?',
            acceptedAnswers: ['Paris'],
          ).toJson(),
          'answers': [
            {
              'name': 'Ben',
              'points': 10,
              'accuracy': 1.0,
              'answer': const ShortAnswer(
                playerId: 'p1',
                questionId: 'q1',
                clientTimestampMicros: 0,
                clockOffsetMicros: 0,
                text: 'Paris',
              ).toJson(),
            },
            {'name': 'Lena', 'points': 0, 'accuracy': 0},
          ],
        },
      ],
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SelfPacedResultsView(results: results)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Ben'), findsOneWidget);
    expect(find.text('Lena'), findsOneWidget);
    expect(find.textContaining('Capital of France?'), findsOneWidget);
    expect(find.text('Ben: Paris'), findsOneWidget);
    expect(find.textContaining('Lena: '), findsOneWidget);
  });
}
