import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quizmo/presentation/app.dart';

/// material_ui lightens the page behind a dialog by default; the app keeps
/// the darker one in both brightnesses.
void main() {
  for (final brightness in Brightness.values) {
    testWidgets('the page behind a dialog is dimmed (${brightness.name})', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: QuizmoApp.buildTheme(brightness),
          home: const Scaffold(),
        ),
      );
      final context = tester.element(find.byType(Scaffold));
      Iterable<Color?> barriers() => tester
          .widgetList<ModalBarrier>(find.byType(ModalBarrier))
          .map((barrier) => barrier.color);

      showDialog<void>(context: context, builder: (_) => const AlertDialog());
      await tester.pumpAndSettle();
      expect(barriers(), contains(Colors.black54));
      Navigator.of(context).pop();
      await tester.pumpAndSettle();

      showModalBottomSheet<void>(
        context: context,
        builder: (_) => const SizedBox(height: 50),
      );
      await tester.pumpAndSettle();
      expect(barriers(), contains(Colors.black54));
    });
  }
}
