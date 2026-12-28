import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/common/quizmo_theme.dart';
import 'package:quizmo/presentation/common/score_progress_chart.dart';
import 'package:quizmo/presentation/player/player_final_page.dart';
import 'package:quizmo/presentation/spectator/tv_final_stage.dart';

const _protocol = GameProtocol(
  title: 'Quiz',
  generatedAtMicros: 0,
  format: ProtocolFormat.standard,
  teamMode: true,
  standings: [
    ProtocolStanding(id: 'a', name: 'Alpha', isTeam: true, score: 30, place: 1),
    ProtocolStanding(id: 'b', name: 'Beta', isTeam: true, score: 10, place: 2),
  ],
  questions: [
    ProtocolQuestion(
      number: 1,
      questionId: 'q1',
      prompt: '**Erste** Frage',
      solution: 'x',
      answers: [],
    ),
    ProtocolQuestion(
      number: 2,
      questionId: 'q2',
      prompt: 'Zweite',
      solution: 'y',
      answers: [],
    ),
    ProtocolQuestion(
      number: 3,
      questionId: 'q3',
      prompt: 'Dritte',
      solution: 'z',
      answers: [],
    ),
  ],
  corrections: [],
  progress: [
    ProgressSeries(
      id: 'a',
      name: 'Alpha',
      isTeam: true,
      values: [0, 10, 20, 30],
    ),
    ProgressSeries(
      id: 'b',
      name: 'Beta',
      isTeam: true,
      values: [0, 5, null, 10],
    ),
  ],
);

void main() {
  testWidgets('tooltip shows question, scores and changes; range slider', (
    tester,
  ) async {
    (int, int)? range;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ScoreProgressChart(
              protocol: _protocol,
              onRangeChanged: (value) => range = value,
            ),
          ),
        ),
      ),
    );
    expect(find.text('Verlauf der Punkte'), findsOneWidget);
    expect(find.text('Alpha: 30'), findsOneWidget);
    final canvas = find.byKey(const ValueKey('score-chart-canvas'));
    final box = tester.getRect(canvas);
    // Tap near question 1 (a third of the plot width, which starts at 44).
    final plotWidth = box.width - 44 - 110;
    await tester.tapAt(Offset(box.left + 44 + plotWidth / 3, box.center.dy));
    await tester.pump();
    expect(find.byKey(const ValueKey('score-chart-tooltip')), findsOneWidget);
    expect(find.text('Frage 1: Erste Frage'), findsOneWidget);
    expect(find.text('Alpha: 10 (+10)'), findsOneWidget);
    expect(find.text('Beta: 5 (+5)'), findsOneWidget);

    // Moving the left handle of the range slider reports the new range.
    final slider = find.byKey(const ValueKey('score-chart-range'));
    final rect = tester.getRect(slider);
    await tester.dragFrom(
      Offset(rect.left + 24, rect.center.dy),
      Offset(rect.width / 3, 0),
    );
    await tester.pump();
    expect(range, isNotNull);
    expect(range!.$1, greaterThan(0));
    expect(find.textContaining('Fragen 1 bis 3'), findsOneWidget);
  });

  testWidgets('player final page and TV end screen show the chart', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlayerFinalPage(
            game: const GameState(protocol: _protocol),
            playerId: null,
          ),
        ),
      ),
    );
    expect(find.byType(ScoreProgressChart), findsOneWidget);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: FittedBox(
            child: SizedBox(
              width: 1920,
              height: 1080,
              child: TvFinalStage(protocol: _protocol),
            ),
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('tv-final-chart')), findsOneWidget);
    // The TV has no input: no slider.
    expect(find.byKey(const ValueKey('score-chart-range')), findsNothing);
  });

  test('the host report (dashboard and preview) shows the chart too', () {
    expect(
      File('lib/presentation/quizmaster/session_report_panel.dart')
          .readAsStringSync(),
      contains('ScoreProgressChart('),
    );
  });

  testWidgets('a colour vision mode adds line patterns and marks', (
    tester,
  ) async {
    Future<void> show(ColorVision vision) => tester.pumpWidget(
      MaterialApp(
        theme: buildQuizmoTheme(Brightness.dark, vision: vision),
        home: const Scaffold(
          body: SingleChildScrollView(
            child: ScoreProgressChart(protocol: _protocol),
          ),
        ),
      ),
    );
    await show(ColorVision.off);
    expect(find.byKey(const ValueKey('chart-key-Alpha')), findsNothing);
    await show(ColorVision.protanopia);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chart-key-Alpha')), findsOneWidget);
    expect(find.byKey(const ValueKey('chart-key-Beta')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
