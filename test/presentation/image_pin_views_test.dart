/// Picture question views (#99): tap or grid cell, then confirm.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/common/pin_picture.dart';
import 'package:quizmo/presentation/player/questions/new_question_views.dart';

import '../core/engine/image_pin_question_test.dart' show question;

void main() {
  testWidgets('a tap marks, only the button sends', (tester) async {
    (double, double)? sent;
    (double, double)? changed;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ImagePinQuestionView(
              question: question.redacted(),
              enabled: true,
              onChanged: (x, y) => changed = (x, y),
              onSubmit: (x, y) => sent = (x, y),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(PinPicture), findsOneWidget);
    final box = tester.getRect(
      find
          .descendant(
            of: find.byType(PinPicture),
            matching: find.byType(GestureDetector),
          )
          .first,
    );
    await tester.tapAt(box.center);
    await tester.pump();
    expect(changed!.$1, closeTo(0.5, 0.02));
    expect(sent, isNull);
    await tester.tap(find.text('Markierung bestätigen'));
    expect(sent!.$2, closeTo(0.5, 0.02));
  });

  testWidgets('the grid cell is the keyboard path', (tester) async {
    (double, double)? changed;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ImagePinQuestionView(
              question: question.redacted(),
              enabled: true,
              onChanged: (x, y) => changed = (x, y),
              onSubmit: (_, _) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pin-grid-cell')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('A1').last);
    await tester.pumpAndSettle();
    expect(changed, (0.1, 0.1));
  });
}
