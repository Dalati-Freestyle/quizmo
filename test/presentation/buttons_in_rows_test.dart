/// Filled buttons of the app's design are as wide as their parent
/// (`Size.fromHeight`). In a row or a scaled box that is endless: the layout of
/// the whole page fails, and what it removed stays on screen. This happened
/// to the host in every team game, because most tests run without the design.
library;

import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/common/quizmo_theme.dart';
import 'package:quizmo/presentation/quizmaster/host_dashboard_page.dart';
import 'package:quizmo/presentation/quizmaster/layout/dashboard_layout.dart';
import 'package:quizmo/presentation/quizmaster/layout/dashboard_section_view.dart';

import '../helpers/memory_recovery_store.dart';

const _first = TrueFalseQuestion(
  id: 'q1',
  prompt: 'Eins?',
  correctAnswer: true,
  adminNotes: 'Notiz zur ersten Frage',
);
const _second = TrueFalseQuestion(
  id: 'q2',
  prompt: 'Zwei?',
  correctAnswer: false,
  adminNotes: 'Notiz zur zweiten Frage',
);

/// How often [text] is painted. Asks the render tree, because a widget that
/// is gone may still be on screen.
int _painted(WidgetTester tester, String text) {
  var count = 0;
  void visit(RenderObject object) {
    final shown = switch (object) {
      RenderParagraph() => object.text.toPlainText(),
      RenderEditable() => object.text?.toPlainText() ?? '',
      _ => '',
    };
    if (shown.contains(text)) count++;
    object.visitChildren(visit);
  }

  visit(tester.renderObject(find.byType(HostDashboardPage)));
  return count;
}

Future<QuizEngineBloc> _host(WidgetTester tester, QuizFormat format) async {
  tester.view.physicalSize = const Size(1494, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildQuizmoTheme(Brightness.dark),
      home: HostDashboardPage(
        quiz: Quiz(
          id: 'a',
          name: 'Team',
          description: '',
          category: 'Test',
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
          format: format,
          questions: const [_first, _second],
          teams: const [
            Team(id: 'a', name: 'Rot'),
            Team(id: 'b', name: 'Blau'),
          ],
        ),
        recoveryStore: MemoryRecoveryStore(),
      ),
    ),
  );
  await _settle(tester);
  final engine = tester
      .state<HostDashboardPageState>(find.byType(HostDashboardPage))
      .engine;
  engine.resumeTokenHashes.addAll({'p1': 'a' * 64, 'p2': 'b' * 64});
  engine
    ..add(const PlayerJoinedEvent(Player(id: 'p1', name: 'Ada', teamId: 'a')))
    ..add(const PlayerJoinedEvent(Player(id: 'p2', name: 'Bob', teamId: 'b')))
    ..add(const StartGameEvent());
  await _settle(tester);
  return engine;
}

/// The countdown ticks, so nothing ever settles.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _leave(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(minutes: 5));
}

void main() {
  testWidgets('the countdown of a team game leaves nothing behind', (
    tester,
  ) async {
    final engine = await _host(tester, const StandardFormat());
    for (final question in [_first, _second]) {
      engine.add(StartRoundEvent(question.id));
      await _settle(tester);
      for (final player in ['p1', 'p2']) {
        engine.add(
          SubmitAnswerEvent(
            TrueFalseAnswer(
              playerId: player,
              questionId: question.id,
              clientTimestampMicros: DateTime.now().microsecondsSinceEpoch,
              clockOffsetMicros: 0,
              value: true,
            ),
          ),
        );
      }
      await _settle(tester);
      expect(tester.takeException(), isNull);
      final skip = find.byKey(const ValueKey('skip-answer-countdown'));
      expect(skip, findsOneWidget);
      expect(tester.getSize(skip).width, lessThan(300));
      engine.add(const RevealRoundEvent());
      await _settle(tester);
      expect(_painted(tester, question.adminNotes), 1);
    }
    expect(_painted(tester, _first.adminNotes), 0);
    await _leave(tester);
  });

  testWidgets('the host can enter the wager of a Daily Double', (tester) async {
    final engine = await _host(
      tester,
      const JeopardyFormat(
        JeopardyBoard(
          rowPoints: [100, 200],
          categories: [
            JeopardyCategory(
              name: 'Mix',
              cells: [
                JeopardyCell(questionId: 'q1', isDailyDouble: true),
                JeopardyCell(questionId: 'q2'),
              ],
            ),
          ],
        ),
      ),
    );
    engine.add(const SelectJeopardyCellEvent('q1'));
    await _settle(tester);
    expect(tester.takeException(), isNull);
    final open = find.widgetWithText(FilledButton, 'Open question');
    expect(open, findsOneWidget);
    expect(tester.getSize(open).width, lessThan(300));

    // Nobody else may answer, and after the reveal the turn moved on.
    engine.add(const PlaceDailyDoubleWagerEvent(50));
    await _settle(tester);
    expect(find.text('Rot answers'), findsOneWidget);
    engine.add(const RevealRoundEvent());
    await _settle(tester);
    expect(find.textContaining('answers first'), findsNothing);
    expect(find.text('Blau answers'), findsNothing);
    await _leave(tester);
  });

  testWidgets('without a server its section leads a game with players', (
    tester,
  ) async {
    await _host(tester, const StandardFormat());
    final sections = tester.widgetList<DashboardSectionView>(
      find.byType(DashboardSectionView),
    );
    expect(sections.first.settings.section, DashboardSection.server);
    await _leave(tester);
  });

  test('no filled button stands in a row with the endless width', () {
    final found = <String>[];
    for (final file
        in Directory('lib/presentation')
            .listSync(recursive: true)
            .whereType<File>()
            .where((file) => file.path.endsWith('.dart'))) {
      final source = file.readAsStringSync();
      for (final match in RegExp(
        r'\bFilledButton(\.tonalIcon|\.tonal|\.icon)?\(',
      ).allMatches(source)) {
        final own = source.substring(match.start, _close(source, match.end));
        if (own.contains('minimumSize')) continue;
        if (_unbounded(_parents(source, match.start))) {
          final line = '\n'.allMatches(source.substring(0, match.start)).length;
          found.add('${file.path}:${line + 1}');
        }
      }
    }
    expect(
      found,
      isEmpty,
      reason: 'Give them a style with minimumSize: Size(0, 44).',
    );
  });
}

/// Whether the closest layout parent gives its children endless width.
bool _unbounded(List<String> parents) {
  for (final parent in parents) {
    if (const {'Row', 'FittedBox', 'UnconstrainedBox'}.contains(parent)) {
      return true;
    }
    // A column hands on what it got.
    if (const {'Column', 'Center', 'Align', 'Padding'}.contains(parent)) {
      continue;
    }
    return false;
  }
  return false;
}

/// End of the call whose bracket opened right before [from].
int _close(String source, int from) {
  var depth = 1;
  var i = from;
  for (; i < source.length && depth > 0; i++) {
    if (source[i] == '(') depth++;
    if (source[i] == ')') depth--;
  }
  return i;
}

/// Names of the calls around [at], the closest first.
List<String> _parents(String source, int at) {
  final names = <String>[];
  var depth = 0;
  for (var i = at - 1; i > 0 && names.length < 6; i--) {
    final char = source[i];
    if (')]}'.contains(char)) depth++;
    if (!'([{'.contains(char)) continue;
    if (depth > 0) {
      depth--;
    } else if (char == '(') {
      final before = source.substring(i < 50 ? 0 : i - 50, i);
      names.add(RegExp(r'[\w.]+$').stringMatch(before) ?? '');
    }
  }
  return names;
}
