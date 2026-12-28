/// Reactions of everybody on the player device (#131): small, at the edge,
/// never in the way. They never catch a tap ([IgnorePointer]) and stay in a
/// narrow strip at the right edge; with "reduce motion" a quiet counter
/// replaces the rising emojis. Off per device in the settings.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../l10n/app_localizations.dart';
import '../settings/reaction_settings.dart';

/// Puts the reactions of [reactions] over [child].
class PlayerReactionLayer extends StatefulWidget {
  const PlayerReactionLayer({
    required this.reactions,
    required this.child,
    this.settings,
    super.key,
  });

  final Stream<List<Reaction>> reactions;
  final Widget child;

  /// Defaults to [ReactionSettings.instance].
  final ReactionSettings? settings;

  /// At most this many rising reactions at once; a phone is small.
  static const maxVisible = 8;

  /// Width of the strip at the right edge the reactions rise in.
  static const double stripWidth = 44;

  @override
  State<PlayerReactionLayer> createState() => _PlayerReactionLayerState();
}

class _Rising {
  _Rising(this.reaction, this.x, this.controller);
  final Reaction reaction;
  final double x;
  final AnimationController controller;
}

class _PlayerReactionLayerState extends State<PlayerReactionLayer>
    with TickerProviderStateMixin {
  final _random = math.Random();
  final List<_Rising> _rising = [];
  StreamSubscription<List<Reaction>>? _subscription;

  /// Counts for "reduce motion", cleared a while after the last reaction.
  final Map<Reaction, int> _counts = {};
  Timer? _clearCounts;

  ReactionSettings get _settings =>
      widget.settings ?? ReactionSettings.instance;

  @override
  void initState() {
    super.initState();
    unawaited(_settings.load());
    _subscription = widget.reactions.listen(_onReactions);
  }

  @override
  void didUpdateWidget(PlayerReactionLayer old) {
    super.didUpdateWidget(old);
    if (old.reactions != widget.reactions) {
      _subscription?.cancel();
      _subscription = widget.reactions.listen(_onReactions);
    }
  }

  void _onReactions(List<Reaction> reactions) {
    if (!mounted || !_settings.visible.value || reactions.isEmpty) return;
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (still) {
      setState(() {
        for (final reaction in reactions) {
          _counts[reaction] = (_counts[reaction] ?? 0) + 1;
        }
      });
      _clearCounts?.cancel();
      _clearCounts = Timer(const Duration(seconds: 4), () {
        if (mounted) setState(_counts.clear);
      });
      return;
    }
    for (final reaction in reactions) {
      if (_rising.length >= PlayerReactionLayer.maxVisible) break;
      final controller = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 2200),
      );
      final item = _Rising(reaction, _random.nextDouble(), controller);
      controller.addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          setState(() => _rising.remove(item));
          controller.dispose();
        }
      });
      setState(() => _rising.add(item));
      controller.forward();
    }
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _clearCounts?.cancel();
    for (final item in _rising) {
      item.controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      widget.child,
      if (_rising.isNotEmpty)
        Positioned(
          right: 0,
          top: 0,
          bottom: 0,
          width: PlayerReactionLayer.stripWidth,
          // Decoration only: never a tap target, never read out.
          child: IgnorePointer(
            child: ExcludeSemantics(
              child: LayoutBuilder(
                builder: (context, constraints) => Stack(
                  clipBehavior: Clip.none,
                  children: [
                    for (final item in _rising)
                      AnimatedBuilder(
                        key: ObjectKey(item),
                        animation: item.controller,
                        builder: (context, child) {
                          final t = item.controller.value;
                          return Positioned(
                            right: 2 + item.x * 10,
                            // From the lower third up to the middle: above
                            // the chat and the reaction buttons.
                            bottom: constraints.maxHeight * (0.3 + 0.35 * t),
                            child: Opacity(
                              opacity: (t < 0.15 ? t / 0.15 : 1 - t).clamp(
                                0.0,
                                0.85,
                              ),
                              child: child,
                            ),
                          );
                        },
                        child: Text(
                          item.reaction.emoji,
                          style: const TextStyle(fontSize: 26),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      if (_counts.isNotEmpty)
        Positioned(
          right: 4,
          top: 4,
          child: IgnorePointer(
            child: _ReactionCounter(counts: Map.of(_counts)),
          ),
        ),
    ],
  );
}

/// "👏 3 · 😂 1": the reactions of the last seconds without motion.
class _ReactionCounter extends StatelessWidget {
  const _ReactionCounter({required this.counts});

  final Map<Reaction, int> counts;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = [
      for (final MapEntry(key: reaction, value: count) in counts.entries)
        '${reaction.emoji} $count',
    ].join(' · ');
    return Semantics(
      label: context.tr('Reaktionen: {0}', [text]),
      child: DecoratedBox(
        key: const ValueKey('player-reaction-counter'),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHigh.withValues(alpha: 0.9),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Text(text, style: theme.textTheme.labelMedium),
        ),
      ),
    );
  }
}
