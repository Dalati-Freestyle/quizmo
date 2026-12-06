/// Small countdown of the running answer clock for the player view.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/models/models.dart';
import '../l10n/app_localizations.dart';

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
  /// Below this screen width an expired timer shows only a deep red `0`.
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

  /// Drawn above scrolling content (with a shadow and no bottom gap), so it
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
    // Phones only show a deep red 0; the text would crowd the question.
    final compact =
        MediaQuery.sizeOf(context).width < RoundCountdown.compactCountdownWidth;
    final expiredText = context.tr("Time's up");
    final label = expired
        ? (compact ? '0' : expiredText)
        : '${(remaining.inMilliseconds / 1000).ceil()} s';
    final deepRed = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFFFF5252)
        : const Color(0xFFB71C1C);
    return Semantics(
      liveRegion: urgent,
      label: context.tr('Verbleibende Zeit: {0}', [
        expired ? expiredText : label,
      ]),
      child: ExcludeSemantics(
        // Keeps the chip off the question below it (also on phones).
        child: Padding(
          padding: EdgeInsets.only(bottom: widget.floating ? 0 : 12),
          child: Container(
            key: const ValueKey('round-countdown'),
            padding: widget.floating
                ? const EdgeInsets.symmetric(horizontal: 14, vertical: 8)
                : const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: urgent ? scheme.errorContainer : scheme.secondaryContainer,
              borderRadius: BorderRadius.circular(20),
              boxShadow: widget.floating
                  ? const [
                      BoxShadow(
                        color: Color(0x40000000),
                        blurRadius: 8,
                        offset: Offset(0, 2),
                      ),
                    ]
                  : null,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.timer_outlined,
                  size: 16,
                  color: urgent
                      ? scheme.onErrorContainer
                      : scheme.onSecondaryContainer,
                ),
                const SizedBox(width: 4),
                Text(
                  label,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: expired && compact
                        ? deepRed
                        : urgent
                        ? scheme.onErrorContainer
                        : scheme.onSecondaryContainer,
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
