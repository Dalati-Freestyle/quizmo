/// The duel between simultaneous presses (#234) for players, TV and host.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../l10n/app_localizations.dart';
import 'quizmo_theme.dart';
import 'warmup_view.dart';

/// Who duels, the signal while it runs, and afterwards who won.
class DuelPanel extends StatelessWidget {
  /// Creates the panel for the duel of [game], which must have one.
  const DuelPanel({
    required this.game,
    this.playerId,
    this.large = false,
    super.key,
  });

  final GameState game;

  /// The player of this device; `null` on TV and host.
  final String? playerId;

  /// For the TV.
  final bool large;

  @override
  Widget build(BuildContext context) {
    final duel = game.round.duel!;
    final theme = Theme.of(context);
    final titleStyle = large
        ? theme.textTheme.headlineLarge?.copyWith(fontSize: 56)
        : theme.textTheme.titleLarge;
    final textStyle = large
        ? theme.textTheme.titleLarge?.copyWith(fontSize: 36)
        : theme.textTheme.bodyLarge;
    String name(String id) => game.players[id]?.name ?? context.tr('Player');
    if (duel.winnerId case final winner?) {
      return Semantics(
        liveRegion: true,
        child: Row(
          key: const ValueKey('duel-result'),
          children: [
            Icon(
              duel.byLot ? Icons.casino_outlined : Icons.emoji_events_outlined,
              size: large ? 48 : 24,
            ),
            const SizedBox(width: QuizmoSpace.sm),
            Expanded(
              child: Text(
                context.tr(
                  duel.byLot
                      ? 'Das Los entscheidet: {0} ist dran'
                      : '{0} gewinnt das Duell',
                  [name(winner)],
                ),
                style: textStyle?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      );
    }
    final playing = duel.isPlaying(playerId);
    return WarmupPhaseBuilder(
      warmup: duel.signal,
      builder: (context, phase) {
        final early = duel.signal.falseStarts.contains(playerId);
        final pressed = playing && duel.signal.hasPressed(playerId);
        final (icon, text) = early
            ? (Icons.front_hand_outlined, 'Zu früh!')
            : pressed
            ? (Icons.check_circle_outline, 'Gedrückt. Wer war schneller?')
            : switch (phase) {
                WarmupPhase.waiting => (
                  Icons.hourglass_empty,
                  'Warte auf das Signal …',
                ),
                WarmupPhase.go => (Icons.bolt, 'Jetzt!'),
                WarmupPhase.over => (
                  Icons.hourglass_bottom,
                  'Wer war schneller?',
                ),
              };
        final go = phase == WarmupPhase.go && !pressed;
        final foreground = go ? theme.colorScheme.onPrimary : null;
        return Column(
          key: const ValueKey('duel'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              context.tr('Duell: {0}', [
                duel.playerIds.map(name).join(' ${context.tr('gegen')} '),
              ]),
              textAlign: TextAlign.center,
              style: titleStyle,
            ),
            if (duel.round > 1)
              Text(
                context.tr('Noch einmal: Duell {0} von {1}', [
                  duel.round,
                  BuzzerDuel.maxRounds,
                ]),
                textAlign: TextAlign.center,
                style: textStyle,
              ),
            // The TV says it in its instruction line.
            if (!large)
              Text(
                context.tr(
                  playing
                      ? 'Ihr habt gleichzeitig gedrückt. Drück beim Signal, nicht vorher!'
                      : 'Gleichzeitig gedrückt! Alle anderen schauen zu.',
                ),
                textAlign: TextAlign.center,
                style: textStyle,
              ),
            SizedBox(height: large ? QuizmoSpace.xl : QuizmoSpace.md),
            // Word and icon change with the colour: never colour alone.
            Semantics(
              liveRegion: true,
              child: Container(
                key: ValueKey('duel-signal-${phase.name}'),
                padding: EdgeInsets.all(
                  large ? QuizmoSpace.xl : QuizmoSpace.md,
                ),
                decoration: BoxDecoration(
                  color: go
                      ? theme.colorScheme.primary
                      : theme.colorScheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(QuizmoRadius.lg),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, size: large ? 72 : 32, color: foreground),
                    const SizedBox(width: QuizmoSpace.md),
                    Flexible(
                      child: Text(
                        context.tr(text),
                        style: titleStyle?.copyWith(color: foreground),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
