/// Countdown after every team answered: until it ends, answers can be replaced.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import 'quizmo_theme.dart';

/// Tells that every team answered and when the answers close.
class AnswerCountdownBanner extends StatefulWidget {
  const AnswerCountdownBanner({
    required this.deadlineMicros,
    required this.hostNowMicros,
    this.onSkip,
    this.fontSize,
    super.key,
  });

  /// `RoundState.answerDeadlineMicros`.
  final int deadlineMicros;

  /// Estimated host clock.
  final int Function() hostNowMicros;

  /// Closes the answers at once (host only).
  final VoidCallback? onSkip;
  final double? fontSize;

  @override
  State<AnswerCountdownBanner> createState() => _AnswerCountdownBannerState();
}

class _AnswerCountdownBannerState extends State<AnswerCountdownBanner> {
  late final Timer _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final left = widget.deadlineMicros - widget.hostNowMicros();
    final seconds = left <= 0 ? 0 : (left / 1000000).ceil();
    return Container(
      key: const ValueKey('answer-countdown'),
      margin: const EdgeInsets.only(bottom: QuizmoSpace.md),
      padding: const EdgeInsets.symmetric(
        horizontal: QuizmoSpace.lg,
        vertical: QuizmoSpace.sm,
      ),
      decoration: BoxDecoration(
        color: scheme.tertiaryContainer,
        borderRadius: BorderRadius.circular(QuizmoRadius.md),
      ),
      child: Row(
        children: [
          Icon(
            Icons.hourglass_bottom,
            size: widget.fontSize,
            color: scheme.onTertiaryContainer,
          ),
          const SizedBox(width: QuizmoSpace.md),
          Expanded(
            child: Text(
              context.tr(
                'Alle Teams haben geantwortet. Antworten schließen in {0} s.',
                [seconds],
              ),
              style: TextStyle(
                fontSize: widget.fontSize,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: scheme.onTertiaryContainer,
              ),
            ),
          ),
          if (widget.onSkip case final onSkip?) ...[
            const SizedBox(width: QuizmoSpace.sm),
            FilledButton.tonal(
              key: const ValueKey('skip-answer-countdown'),
              // The theme makes filled buttons as wide as their parent, which
              // is endless in a row.
              style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: onSkip,
              child: Text(context.tr('Jetzt schließen')),
            ),
          ],
        ],
      ),
    );
  }
}
