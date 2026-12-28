/// Small countdown of the running answer clock for the player view.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../l10n/app_localizations.dart';
import 'circus.dart';
import 'quizmo_theme.dart';

/// Remaining answer time of [game]'s round at host instant [hostNowMicros].
///
/// Returns `null` when no answer clock runs: no question, answers closed,
/// poker betting, or no positive time limit. A restarted clock (Jeopardy
/// steal round, end of poker betting) counts from its restart. While the host
/// is paused for recovery the clock stands still at the snapshot time.
/// [teamId] adds the extra time of its "Zusatzzeit" joker.
Duration? remainingAnswerTime(
  GameState game,
  int hostNowMicros, {
  String? teamId,
}) {
  final round = game.round;
  final question = round.question;
  if (question == null ||
      round.status != RoundStatus.acceptingAnswers ||
      round.timerStartedAtHostMicros == null ||
      (game.poker?.betting ?? false) ||
      !question.hasTimeLimit) {
    return null;
  }
  final now = game.recoveryPaused ? game.hostTimeMicros : hostNowMicros;
  final remaining =
      question.timeLimit +
      (game.jokers?.extraTimeFor(teamId) ?? Duration.zero) -
      round.timerElapsedAt(now);
  return remaining.isNegative ? Duration.zero : remaining;
}

/// Shows the remaining answer time as a small chip.
///
/// [hostNowMicros] must return the host clock as estimated by the clock
/// synchronisation (local time minus the measured offset), so the value
/// matches the TV instead of the possibly skewed device clock.
class RoundCountdown extends StatefulWidget {
  /// Below this screen width an expired timer shows only a `0` on red.
  static const compactCountdownWidth = 600.0;

  /// Creates the countdown.
  const RoundCountdown({
    required this.game,
    required this.hostNowMicros,
    this.floating = false,
    this.teamId,
    super.key,
  });

  /// Team of this device, for the extra time of its joker.
  final String? teamId;

  /// Space a floating countdown covers at the top of the content below it.
  static const floatingHeight = 40.0;

  /// Drawn above scrolling content (opaque, without a bottom gap), so it
  /// stays visible wherever the player scrolls.
  final bool floating;

  /// Latest snapshot.
  final GameState game;

  /// Current host time estimate.
  final int Function() hostNowMicros;

  @override
  State<RoundCountdown> createState() => _RoundCountdownState();
}

class _RoundCountdownState extends State<RoundCountdown> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final remaining = remainingAnswerTime(
      widget.game,
      widget.hostNowMicros(),
      teamId: widget.teamId,
    );
    if (remaining == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final urgent = remaining <= const Duration(seconds: 5);
    final expired = remaining == Duration.zero;
    // Phones only show a 0 on red; the text would crowd the question.
    final compact =
        MediaQuery.sizeOf(context).width < RoundCountdown.compactCountdownWidth;
    final expiredText = context.tr("Time's up");
    final label = expired
        ? (compact ? '0' : expiredText)
        : '${(remaining.inMilliseconds / 1000).ceil()} s';
    // Calm while there is time, the red accent for the last seconds, the
    // error role when over.
    final (background, foreground, border) = expired
        ? (scheme.error, scheme.onError, scheme.error)
        : urgent
        ? (scheme.tertiary, scheme.onTertiary, scheme.tertiary)
        : (
            scheme.surfaceContainerHigh,
            scheme.onSurface,
            scheme.outlineVariant,
          );
    final chip = _chip(
      context,
      label: label,
      expiredText: expiredText,
      urgent: urgent,
      expired: expired,
      background: background,
      foreground: foreground,
      border: border,
    );
    if (!widget.floating) return chip;
    // On a phone the clock is also a fuse that burns down next to the
    // number, on the page colour so that nothing scrolls through it.
    final question = widget.game.round.question!;
    final total =
        question.timeLimit +
        (widget.game.jokers?.extraTimeFor(widget.teamId) ?? Duration.zero);
    return ColoredBox(
      color: scheme.surface,
      child: Row(
        children: [
          Expanded(
            child: FuseBar(
              remaining: total.inMicroseconds <= 0
                  ? 0
                  : remaining.inMicroseconds / total.inMicroseconds,
              urgent: urgent,
              height: 8,
            ),
          ),
          const SizedBox(width: QuizmoSpace.md),
          chip,
        ],
      ),
    );
  }

  Widget _chip(
    BuildContext context, {
    required String label,
    required String expiredText,
    required bool urgent,
    required bool expired,
    required Color background,
    required Color foreground,
    required Color border,
  }) {
    return Semantics(
      liveRegion: urgent,
      label: context.tr('Verbleibende Zeit: {0}', [
        expired ? expiredText : label,
      ]),
      child: ExcludeSemantics(
        // Keeps the chip off the question below it (also on phones).
        child: Padding(
          padding: EdgeInsets.only(
            bottom: widget.floating ? 0 : QuizmoSpace.md,
          ),
          child: AnimatedContainer(
            key: const ValueKey('round-countdown'),
            duration: QuizmoMotion.of(context, QuizmoMotion.base),
            padding: widget.floating
                ? const EdgeInsets.symmetric(
                    horizontal: QuizmoSpace.md,
                    vertical: QuizmoSpace.sm,
                  )
                : const EdgeInsets.symmetric(
                    horizontal: QuizmoSpace.md,
                    vertical: QuizmoSpace.xs,
                  ),
            decoration: BoxDecoration(
              // Opaque with a hairline: it floats above scrolling content.
              color: background,
              borderRadius: BorderRadius.circular(QuizmoRadius.pill),
              border: Border.all(color: border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  expired
                      ? Icons.timer_off_outlined
                      : urgent
                      ? Icons.timer
                      : Icons.timer_outlined,
                  size: 18,
                  color: foreground,
                ),
                const SizedBox(width: QuizmoSpace.xs),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 16,
                    height: 1.25,
                    fontWeight: FontWeight.w800,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: foreground,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
