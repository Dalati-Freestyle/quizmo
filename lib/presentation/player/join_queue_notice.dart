/// "You are number n in the line" while many devices join at once (#152).
library;

import 'package:material_ui/material_ui.dart';

import '../../core/protocol/messages.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';

/// What a waiting player reads; pure, so tests and screen readers share it.
String joinQueueText(BuildContext context, JoinQueuedMessage queue) {
  final wait = queue.waitMillis;
  if (wait == null) {
    return context.tr(
      'Gerade treten viele bei. Du bist Nummer {0} in der Reihe und kommst gleich dran.',
      [queue.position],
    );
  }
  // Rounded up: "about 1 second" reads better than "0 seconds".
  final seconds = (wait / 1000).ceil().clamp(1, 600);
  return context.tr(
    'Gerade treten viele bei. Du bist Nummer {0} in der Reihe und in etwa {1} s dran.',
    [queue.position, seconds],
  );
}

/// The notice above the join form.
class JoinQueueNotice extends StatelessWidget {
  /// Creates the notice for [queue].
  const JoinQueueNotice(this.queue, {super.key});

  /// The host's last word about the line.
  final JoinQueuedMessage queue;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: Row(
        key: const ValueKey('join-queue-notice'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.hourglass_top, size: 20, color: scheme.primary),
          const SizedBox(width: QuizmoSpace.sm),
          Expanded(child: Text(joinQueueText(context, queue))),
        ],
      ),
    );
  }
}
