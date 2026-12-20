/// A dialog that shows a long import running (#125): the step, a bar that
/// fills when the amount is known, never closable by a stray tap. It only
/// appears when the work takes longer than a moment.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/data/import_progress.dart';
import '../l10n/app_localizations.dart';
import 'quizmo_theme.dart';

/// Runs [work] with a progress dialog titled [title]; [work] gets a
/// function to name its current step. Steps reported deeper down (the
/// media store) appear too.
Future<T> runWithProgress<T>(
  BuildContext context, {
  required String title,
  required Future<T> Function(void Function(String label) step) work,
  Duration delay = const Duration(milliseconds: 300),
}) async {
  final status = ValueNotifier(const ProgressStep('Wird vorbereitet'));
  final navigator = Navigator.of(context, rootNavigator: true);
  var shown = false;
  var finished = false;
  Future<void>? closed;
  final timer = Timer(delay, () {
    if (finished || !navigator.mounted) return;
    shown = true;
    closed = (showDialog<void>(
      context: navigator.context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: _ProgressDialog(title: title, status: status),
      ),
    ));
  });
  try {
    return await Progress.run(
      (step) => status.value = step,
      () => work((label) => status.value = ProgressStep(label)),
    );
  } finally {
    finished = true;
    timer.cancel();
    if (shown && navigator.mounted) navigator.pop();
    // The dialog reads the status until it is gone.
    final dialog = closed;
    if (dialog == null) {
      status.dispose();
    } else {
      unawaited(dialog.whenComplete(status.dispose));
    }
  }
}

class _ProgressDialog extends StatelessWidget {
  const _ProgressDialog({required this.title, required this.status});

  final String title;
  final ValueNotifier<ProgressStep> status;

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const ValueKey('progress-dialog'),
    title: Text(title),
    content: ValueListenableBuilder<ProgressStep>(
      valueListenable: status,
      builder: (context, step, _) => Semantics(
        liveRegion: true,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              step.total > 0
                  ? context.tr('{0}: {1} von {2}', [
                      context.tr(step.label),
                      step.done,
                      step.total,
                    ])
                  : '${context.tr(step.label)} …',
            ),
            const SizedBox(height: QuizmoSpace.md),
            LinearProgressIndicator(value: step.fraction),
          ],
        ),
      ),
    ),
  );
}
