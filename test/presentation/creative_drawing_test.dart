/// Drawing on a touch screen (#101): every stroke belongs to the drawing,
/// the page around it stays where it is.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:quizmo/presentation/player/questions/creative_question_view.dart';

void main() {
  Future<ScrollPosition> open(
    WidgetTester tester, {
    bool enabled = true,
  }) async {
    tester.view.physicalSize = const Size(360, 500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        home: Scaffold(
          body: ListView(
            controller: scroll,
            children: [
              CreativeQuestionView(
                question: const CreativeQuestion(id: 'q', prompt: 'Draw'),
                enabled: enabled,
                onSubmit: ({bytes, mimeType = '', text = ''}) async {},
              ),
              const SizedBox(height: 800),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return scroll.position;
  }

  Future<void> stroke(WidgetTester tester, Offset by) async {
    final finger = await tester.startGesture(const Offset(180, 200));
    for (var step = 0; step < 10; step++) {
      await finger.moveBy(by / 10);
      await tester.pump(const Duration(milliseconds: 16));
    }
    await finger.up();
    await tester.pumpAndSettle();
  }

  bool canSend(WidgetTester tester) =>
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('creative-send')))
          .onPressed !=
      null;

  testWidgets('an upright stroke draws and does not scroll', (tester) async {
    final page = await open(tester);
    await stroke(tester, const Offset(0, -120));
    expect(page.pixels, 0);
    expect(canSend(tester), isTrue);
    // One stroke: taking it back leaves an empty drawing.
    await tester.tap(find.byIcon(Icons.undo));
    await tester.pumpAndSettle();
    expect(canSend(tester), isFalse);
  });

  testWidgets('a tap makes a dot, a second finger does not disturb', (
    tester,
  ) async {
    await open(tester);
    final first = await tester.startGesture(const Offset(100, 100));
    final second = await tester.startGesture(const Offset(250, 100));
    await second.moveBy(const Offset(0, 40));
    await second.up();
    await first.up();
    await tester.pumpAndSettle();
    expect(canSend(tester), isTrue);
    await tester.tap(find.byIcon(Icons.undo));
    await tester.pumpAndSettle();
    expect(canSend(tester), isFalse);
  });

  testWidgets('a closed drawing scrolls like the rest of the page', (
    tester,
  ) async {
    final page = await open(tester, enabled: false);
    await stroke(tester, const Offset(0, -120));
    expect(page.pixels, greaterThan(0));
  });
}
