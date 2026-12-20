import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/self_paced_client.dart';
import 'package:quizmo/presentation/selfpaced/self_paced_page.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  testWidgets('a player joins, answers and sees the end', (tester) async {
    final now = DateTime.now().toUtc();
    var answered = false;
    final requests = <String>[];
    final mock = MockClient((request) async {
      requests.add(request.url.path);
      http.Response json(Object body) => http.Response(
        jsonEncode(body),
        200,
        headers: {'content-type': 'application/json'},
      );
      return switch (request.url.pathSegments.last) {
        'info' => json({
          'title': 'Alone',
          'description': '',
          'deadlineMicros': now
              .add(const Duration(days: 1))
              .microsecondsSinceEpoch,
          'questions': 1,
          'over': false,
          'nowMicros': now.microsecondsSinceEpoch,
        }),
        'join' => json({'participantId': 'p1', 'token': 'secret'}),
        'current' =>
          answered
              ? json({'done': true, 'points': 100})
              : json({
                  'question': const TrueFalseQuestion(
                    id: 'q1',
                    prompt: 'Is the sky blue?',
                  ).toJson(),
                  'number': 1,
                  'count': 1,
                  'endsAtMicros': now
                      .add(const Duration(minutes: 5))
                      .microsecondsSinceEpoch,
                  'nowMicros': now.microsecondsSinceEpoch,
                }),
        'answer' => () {
          answered = true;
          final body = jsonDecode(request.body) as Map<String, Object?>;
          expect((body['answer']! as Map)['questionId'], 'q1');
          return json({'ok': true});
        }(),
        _ => http.Response('{}', 404),
      };
    });
    final launch = Uri.parse(
      'https://quiz.example.com/?view=selfpaced&run=run1',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: SelfPacedPage(
          launchUri: launch,
          client: SelfPacedClient(origin: launch, httpClient: mock),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Alone'), findsWidgets);

    await tester.enterText(find.byType(TextField), 'Ben');
    await tester.tap(find.byType(FilledButton));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('Is the sky blue?'), findsWidgets);

    await tester.ensureVisible(find.byKey(const ValueKey('true-false-true')));
    await tester.tap(find.byKey(const ValueKey('true-false-true')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(answered, isTrue);
    expect(find.byIcon(Icons.flag_outlined), findsOneWidget);
    expect(requests.where((path) => path.endsWith('/join')), hasLength(1));
  });
}
