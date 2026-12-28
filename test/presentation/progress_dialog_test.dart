/// Long imports show a progress bar (#125): the step, counts reported deep
/// down (the media store), never for a quick one.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/import_progress.dart';
import 'package:quizmo/presentation/common/progress_dialog.dart';

void main() {
  Future<BuildContext> pump(WidgetTester tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            context = c;
            return const Scaffold();
          },
        ),
      ),
    );
    return context;
  }

  testWidgets('steps and counts show while the work runs, then it closes', (
    tester,
  ) async {
    final context = await pump(tester);
    final release = Completer<void>();
    final result = runWithProgress(
      context,
      title: 'Import',
      work: (step) async {
        step('Datei wird gelesen');
        await release.future;
        Progress.report(
          const ProgressStep('Medien werden gespeichert', done: 3, total: 10),
        );
        await Future<void>.delayed(const Duration(seconds: 1));
        return 42;
      },
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('progress-dialog')), findsOneWidget);
    expect(find.text('Datei wird gelesen …'), findsOneWidget);
    release.complete();
    await tester.pump();
    expect(find.text('Medien werden gespeichert: 3 von 10'), findsOneWidget);
    final bar = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(bar.value, closeTo(0.3, 1e-9));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(await result, 42);
    expect(find.byKey(const ValueKey('progress-dialog')), findsNothing);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('a quick job shows no dialog', (tester) async {
    final context = await pump(tester);
    final result = runWithProgress(
      context,
      title: 'Import',
      work: (_) async => 1,
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const ValueKey('progress-dialog')), findsNothing);
    expect(await result, 1);
    await tester.pump(const Duration(seconds: 2));
  });
}
