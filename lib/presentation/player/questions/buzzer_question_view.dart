/// Player renderer for `BuzzerQuestion`.
library;

import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';

import '../../../core/models/models.dart';
import '../../../core/sync/clock.dart';
import '../../common/buzzer_button.dart';
import '../../common/buzzer_hold.dart';
import '../../common/quiz_markdown.dart';
import '../../common/quizmo_theme.dart';
import '../../common/stage_beside.dart';
import '../../common/warmup_view.dart';
import 'new_question_views.dart';

/// Shows the prompt and the latency compensated buzzer.
class BuzzerQuestionView extends StatelessWidget {
  /// Creates the view.
  const BuzzerQuestionView({
    required this.question,
    required this.round,
    required this.playerId,
    required this.hasBuzzed,
    required this.onBuzz,
    required this.latency,
    this.enabled = true,
    this.showButton = true,
    super.key,
  });

  /// Whether the buzzer stands above the prompt. `false` when the player page
  /// pins it in a [BuzzerPad] outside the scrolling content (#58).
  final bool showButton;

  /// The question on stage, redacted until the reveal.
  final BuzzerQuestion question;

  /// Authoritative round state pushed by the host.
  final RoundState round;

  /// Identifier of this client.
  final String? playerId;

  /// Whether this client already pressed during the current window.
  final bool hasBuzzed;

  /// Invoked synchronously on pointer down.
  final VoidCallback onBuzz;

  /// The measured clock, shown for transparency ([LatencyBadge]).
  final Widget latency;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showButton) ...[
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 260),
              child: AspectRatio(
                aspectRatio: 1,
                child: BuzzerPad(
                  round: round,
                  playerId: playerId,
                  hasBuzzed: hasBuzzed,
                  onBuzz: onBuzz,
                  enabled: enabled,
                ),
              ),
            ),
          ),
          const SizedBox(height: QuizmoSpace.xl),
        ],
        if (!StageBeside.of(context)) ...[
          QuizMarkdown(
            question.prompt,
            textAlign: TextAlign.center,
            style: promptStyle(context, question),
          ),
          const SizedBox(height: QuizmoSpace.lg),
        ],
        latency,
        if (round.status == RoundStatus.revealed &&
            question.expectedAnswer != null &&
            !StageBeside.of(context)) ...[
          const SizedBox(height: QuizmoSpace.lg),
          DecoratedBox(
            decoration: BoxDecoration(
              color: QuizmoColors.of(context).successContainer,
              borderRadius: BorderRadius.circular(QuizmoRadius.md),
              border: Border.all(
                color: QuizmoColors.of(context).success,
                width: 2,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: QuizmoSpace.lg,
                vertical: QuizmoSpace.md,
              ),
              child: Text(
                context.tr("Answer: {0}", [question.expectedAnswer]),
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge?.copyWith(
                  color: QuizmoColors.of(context).onSuccessContainer,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// The buzzer itself with its state line (queue position, locked, ...), in
/// whatever square it is given.
class BuzzerPad extends StatelessWidget {
  const BuzzerPad({
    required this.round,
    required this.playerId,
    required this.hasBuzzed,
    required this.onBuzz,
    this.enabled = true,
    this.autofocus = false,
    super.key,
  });

  final RoundState round;
  final String? playerId;
  final bool hasBuzzed;

  /// Invoked synchronously on pointer down.
  final VoidCallback onBuzz;
  final bool enabled;

  /// Takes the keyboard when nothing else has it, so the space bar buzzes.
  final bool autofocus;

  @override
  Widget build(BuildContext context) => switch (round.duel) {
    final duel? when enabled && duel.isPlaying(playerId) => WarmupPhaseBuilder(
      warmup: duel.signal,
      builder: (context, phase) => BuzzerButton(
        mode: duel.signal.hasPressed(playerId)
            ? BuzzerMode.submitted
            : phase == WarmupPhase.over
            ? BuzzerMode.locked
            : BuzzerMode.ready,
        quiet: phase == WarmupPhase.waiting,
        label: phase == WarmupPhase.waiting ? 'Warte …' : 'Jetzt!',
        autofocus: autofocus,
        onPressed: onBuzz,
      ),
    ),
    _ => BuzzerHoldBuilder(round: round, builder: _build),
  };

  Widget _build(BuildContext context, bool held) {
    final id = playerId;
    final isLockedOut = id != null && round.lockedOutPlayerIds.contains(id);
    final hasFloor = id != null && round.activePlayerId == id;
    final rank = id == null ? -1 : round.rankOf(id);

    final mode = switch (round.status) {
      _ when !enabled => BuzzerMode.locked,
      _ when hasFloor => BuzzerMode.won,
      RoundStatus.acceptingAnswers when isLockedOut => BuzzerMode.locked,
      RoundStatus.acceptingAnswers when hasBuzzed => BuzzerMode.submitted,
      RoundStatus.acceptingAnswers when held => BuzzerMode.locked,
      RoundStatus.acceptingAnswers => BuzzerMode.ready,
      _ => BuzzerMode.locked,
    };

    final hint = switch (mode) {
      BuzzerMode.won => context.tr("You have the floor — answer out loud!"),
      BuzzerMode.submitted =>
        rank >= 0
            ? context.tr("Queued at position {0}", [rank + 1])
            : context.tr("Sent…"),
      BuzzerMode.locked when round.checkingLate => context.tr("Time's up"),
      BuzzerMode.locked when isLockedOut => context.tr("Locked out this round"),
      BuzzerMode.locked when held && enabled => context.tr("Gleich geht's los"),
      BuzzerMode.locked => context.tr("Buzzer closed"),
      BuzzerMode.ready => null,
    };
    return BuzzerButton(
      mode: mode,
      hint: hint,
      autofocus: autofocus,
      onPressed: onBuzz,
    );
  }
}

/// The buzzer pinned to the thumb zone of the player page (#58): below the
/// scrolling question in portrait, beside it in landscape. It takes the
/// largest square that leaves the question room, at least [minSize].
class BuzzerDock extends StatelessWidget {
  const BuzzerDock({
    required this.pad,
    required this.edge,
    this.beside = false,
    super.key,
  });

  final Widget pad;

  /// Beside the question (landscape, mouse): aligned with its top.
  final bool beside;

  /// Width the dock takes in a row.
  double get width => edge + 16;

  /// Edge of the square buzzer, from [edgeFor].
  final double edge;

  /// Smallest edge of the buzzer, still easy to hit with a thumb.
  static const minSize = 120.0;

  /// Largest edge, as before the dock.
  static const maxSize = 260.0;

  /// The edge of the buzzer on a stage of [size]: 40 % of its height (of its
  /// width when [side]), between [minSize] and [maxSize], never larger than
  /// the stage itself.
  static double edgeFor(Size size, {required bool side}) {
    // Beside the question a mouse aims at it: a third of the height is enough.
    // The button needs 180 px for its icon and lines (BuzzerButton).
    final share = side ? size.height * 0.35 : size.height * 0.4;
    final limit = side ? size.height - 28 : size.width;
    return share
        .clamp(side ? 180.0 : minSize, maxSize)
        .clamp(0.0, limit)
        .toDouble();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: beside
        ? const EdgeInsets.only(
            top: 20,
            right: QuizmoSpace.sm,
            bottom: QuizmoSpace.sm,
          )
        : const EdgeInsets.all(QuizmoSpace.sm),
    child: Align(
      key: const ValueKey('buzzer-dock'),
      alignment: beside ? Alignment.topCenter : Alignment.center,
      widthFactor: 1,
      heightFactor: beside ? null : 1,
      child: SizedBox.square(dimension: edge, child: pad),
    ),
  );
}

/// How well the clock of this device matches the host's.
class LatencyBadge extends StatelessWidget {
  /// Shows one measurement.
  const LatencyBadge({
    required this.clockOffsetMicros,
    required this.roundTripMicros,
    super.key,
  });

  /// Measured `client - host` offset.
  final int clockOffsetMicros;

  /// Round trip time backing the offset; 0 before the first measurement.
  final int roundTripMicros;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: QuizmoSpace.md,
          vertical: QuizmoSpace.xs,
        ),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainer,
          borderRadius: BorderRadius.circular(QuizmoRadius.pill),
        ),
        child: Text(
          roundTripMicros == 0
              ? context.tr("Clock not synced yet")
              : context.tr("Latency {0} · clock offset {1}", [
                  formatMicrosAsMillis(roundTripMicros ~/ 2),
                  formatSignedMicrosAsMillis(clockOffsetMicros),
                ]),
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}
