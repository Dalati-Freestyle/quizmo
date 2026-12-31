/// The reaction game of the lobby (#174) for players, TV and host.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/engine/quiz_engine_bloc.dart';
import '../../core/models/models.dart';
import '../../core/sync/clock.dart';
import '../l10n/app_localizations.dart';
import 'buzzer_button.dart';
import 'host_clock.dart';
import 'quizmo_theme.dart';

/// `0.312 s` (German `0,312 s`) for a reaction in microseconds.
String warmupTime(BuildContext context, int micros) =>
    context.decimals('${(micros / 1000000).toStringAsFixed(3)} s');

/// Rebuilds [builder] exactly when the phase of [warmup] changes on the host
/// clock, so the signal comes at the same instant on every device.
class WarmupPhaseBuilder extends StatefulWidget {
  /// Creates the builder.
  const WarmupPhaseBuilder({
    required this.warmup,
    required this.builder,
    super.key,
  });

  final WarmupState warmup;
  final Widget Function(BuildContext context, WarmupPhase phase) builder;

  @override
  State<WarmupPhaseBuilder> createState() => _WarmupPhaseBuilderState();
}

class _WarmupPhaseBuilderState extends State<WarmupPhaseBuilder> {
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = HostClock.maybeOf(context)?.call() ?? steadyNowMicros();
    final warmup = widget.warmup;
    final phase = warmup.phaseAt(now);
    _timer?.cancel();
    final next = switch (phase) {
      WarmupPhase.waiting => warmup.signalAtMicros,
      WarmupPhase.go =>
        warmup.signalAtMicros + WarmupState.window.inMicroseconds,
      WarmupPhase.over => null,
    };
    if (next != null) {
      _timer = Timer(Duration(microseconds: next - now), () {
        if (mounted) setState(() {});
      });
    }
    return widget.builder(context, phase);
  }
}

/// The player's side: one big button and what to do with it.
class WarmupPlayerView extends StatelessWidget {
  /// Creates the view.
  const WarmupPlayerView({
    required this.game,
    required this.playerId,
    required this.onPress,
    super.key,
  });

  final GameState game;
  final String? playerId;

  /// Invoked synchronously on pointer down.
  final VoidCallback onPress;

  @override
  Widget build(BuildContext context) => WarmupPhaseBuilder(
    warmup: game.warmup!,
    builder: (context, phase) {
      final theme = Theme.of(context);
      final warmup = game.warmup!;
      final pressed = warmup.hasPressed(playerId);
      final time = warmup.times[playerId];
      final (icon, text) = switch (phase) {
        _ when warmup.unsynced.contains(playerId) => (
          Icons.sync_problem,
          context.tr(
            'Die Uhr deines Geräts ist noch nicht abgeglichen. Gleich klappt es.',
          ),
        ),
        _ when warmup.falseStarts.contains(playerId) => (
          Icons.front_hand_outlined,
          context.tr('Zu früh! Nächster Durchgang, neues Glück.'),
        ),
        _ when time != null => (
          Icons.check_circle_outline,
          context.tr('Deine Zeit: {0}', [warmupTime(context, time)]),
        ),
        WarmupPhase.waiting => (
          Icons.hourglass_empty,
          context.tr('Warte auf das Signal …'),
        ),
        WarmupPhase.go => (Icons.bolt, context.tr('Jetzt!')),
        WarmupPhase.over => (
          Icons.timer_off_outlined,
          context.tr('Dieser Durchgang ist vorbei.'),
        ),
      };
      final go = phase == WarmupPhase.go && !pressed;
      return Column(
        key: const ValueKey('warmup-player'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.tr('Aufwärmen: Wer reagiert am schnellsten?'),
            textAlign: TextAlign.center,
            style: theme.textTheme.titleLarge,
          ),
          const SizedBox(height: QuizmoSpace.md),
          // Word and icon change with the colour: never colour alone.
          Semantics(
            liveRegion: true,
            child: Container(
              key: ValueKey('warmup-signal-${phase.name}'),
              padding: const EdgeInsets.all(QuizmoSpace.lg),
              decoration: BoxDecoration(
                color: go
                    ? theme.colorScheme.primary
                    : theme.colorScheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(QuizmoRadius.lg),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    icon,
                    size: 32,
                    color: go ? theme.colorScheme.onPrimary : null,
                  ),
                  const SizedBox(width: QuizmoSpace.md),
                  Flexible(
                    child: Text(
                      text,
                      style: theme.textTheme.titleLarge?.copyWith(
                        color: go ? theme.colorScheme.onPrimary : null,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: QuizmoSpace.lg),
          Center(
            child: SizedBox.square(
              dimension: 220,
              child: BuzzerButton(
                key: const ValueKey('warmup-buzzer'),
                mode: pressed
                    ? BuzzerMode.submitted
                    : phase == WarmupPhase.over
                    ? BuzzerMode.locked
                    : BuzzerMode.ready,
                onPressed: onPress,
              ),
            ),
          ),
          const SizedBox(height: QuizmoSpace.lg),
          WarmupRanking(game: game, highlightId: playerId, rows: 5),
        ],
      );
    },
  );
}

/// The best times of the lobby; the own line always shows.
class WarmupRanking extends StatelessWidget {
  /// Creates the list.
  const WarmupRanking({
    required this.game,
    this.highlightId,
    this.rows = 8,
    this.fontSize,
    super.key,
  });

  final GameState game;
  final String? highlightId;
  final int rows;

  /// Larger text for the TV.
  final double? fontSize;

  @override
  Widget build(BuildContext context) {
    final ranking = game.warmup!.ranking
        .where((entry) => game.players.containsKey(entry.$1))
        .toList();
    final shown = [
      ...ranking.take(rows),
      ...ranking.skip(rows).where((entry) => entry.$1 == highlightId),
    ];
    final base = Theme.of(context).textTheme.titleMedium?.copyWith(
      fontSize: fontSize,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    if (shown.isEmpty) {
      return Text(
        context.tr('Noch keine Zeiten.'),
        textAlign: fontSize == null ? TextAlign.center : TextAlign.start,
        style: base,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (id, place, best) in shown)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: QuizmoSpace.xs),
            child: DefaultTextStyle.merge(
              style: base?.copyWith(
                fontWeight: id == highlightId ? FontWeight.w800 : null,
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: (fontSize ?? 16) * 2.4,
                    child: Text('$place.'),
                  ),
                  Expanded(
                    child: Text(
                      id == highlightId
                          ? context.tr('{0} (Du)', [game.players[id]!.name])
                          : game.players[id]!.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Text(warmupTime(context, best)),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// The TV's side: the signal as large as the stage allows, and the board.
class WarmupTvStage extends StatelessWidget {
  /// Creates the stage.
  const WarmupTvStage({required this.game, super.key});

  final GameState game;

  @override
  Widget build(BuildContext context) => WarmupPhaseBuilder(
    warmup: game.warmup!,
    builder: (context, phase) {
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      final go = phase == WarmupPhase.go;
      final (icon, text) = switch (phase) {
        WarmupPhase.waiting => (
          Icons.hourglass_empty,
          context.tr('Warte auf das Signal …'),
        ),
        WarmupPhase.go => (Icons.bolt, context.tr('Jetzt!')),
        WarmupPhase.over => (Icons.flag_outlined, context.tr('Geschafft!')),
      };
      return Row(
        key: const ValueKey('warmup-tv'),
        children: [
          Expanded(
            child: Container(
              key: ValueKey('warmup-tv-${phase.name}'),
              height: double.infinity,
              decoration: BoxDecoration(
                color: go ? scheme.primary : scheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(QuizmoRadius.xl),
              ),
              padding: const EdgeInsets.all(QuizmoSpace.xxl),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  children: [
                    Icon(
                      icon,
                      size: 240,
                      color: go ? scheme.onPrimary : scheme.onSurfaceVariant,
                    ),
                    Text(
                      text,
                      style: theme.textTheme.displayLarge?.copyWith(
                        fontSize: 96,
                        color: go ? scheme.onPrimary : scheme.onSurface,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: QuizmoSpace.xxl),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  context.tr('Wer reagiert am schnellsten?'),
                  style: theme.textTheme.headlineMedium?.copyWith(fontSize: 44),
                ),
                const SizedBox(height: QuizmoSpace.xl),
                WarmupRanking(game: game, fontSize: 32),
              ],
            ),
          ),
        ],
      );
    },
  );
}

/// The host's controls in the start section.
class WarmupHostControls extends StatelessWidget {
  /// Creates the controls.
  const WarmupHostControls({
    required this.game,
    required this.engine,
    super.key,
  });

  final GameState game;
  final QuizEngineBloc engine;

  @override
  Widget build(BuildContext context) {
    final warmup = game.warmup;
    final unsynced = [
      for (final id in warmup?.unsynced ?? const <String>{})
        ?game.players[id]?.name,
    ];
    return Column(
      key: const ValueKey('warmup-host'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: QuizmoSpace.sm,
          children: [
            TextButton.icon(
              key: const ValueKey('warmup-start'),
              onPressed: game.connectedPlayers.isEmpty
                  ? null
                  : () => engine.add(const StartWarmupEvent()),
              icon: const Icon(Icons.bolt_outlined),
              label: Text(
                warmup == null
                    ? context.tr('Aufwärmen: Reaktionsspiel starten')
                    : context.tr('Nächster Durchgang'),
              ),
            ),
            if (warmup != null)
              TextButton(
                key: const ValueKey('warmup-stop'),
                onPressed: () => engine.add(const StopWarmupEvent()),
                child: Text(context.tr('Aufwärmen beenden')),
              ),
          ],
        ),
        Text(
          context.tr(
            'Zählt nicht zum Spiel. Testet nebenbei Buzzer, Uhrabgleich und Verbindung aller Geräte.',
          ),
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
        if (warmup != null) ...[
          const SizedBox(height: QuizmoSpace.sm),
          Text(
            context.tr('Durchgang {0}: {1} von {2} gedrückt', [
              warmup.run,
              warmup.times.length +
                  warmup.falseStarts.length +
                  warmup.unsynced.length,
              game.connectedPlayers.length,
            ]),
          ),
          WarmupRanking(game: game),
          if (unsynced.isNotEmpty)
            Row(
              children: [
                Icon(
                  Icons.sync_problem,
                  color: QuizmoColors.of(context).warning,
                ),
                const SizedBox(width: QuizmoSpace.sm),
                Expanded(
                  child: Text(
                    context.tr(
                      'Uhr nicht abgeglichen: {0}. Der Technikcheck zeigt mehr.',
                      [unsynced.join(', ')],
                    ),
                  ),
                ),
              ],
            ),
        ],
      ],
    );
  }
}
