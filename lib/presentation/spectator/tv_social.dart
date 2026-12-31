/// Live reactions rising on the TV (#106) and the latest chat messages
/// (#112, only when the host shows them).
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../common/player_avatar.dart';
import '../common/quizmo_theme.dart';
import '../common/host_clock.dart';

import '../../core/models/models.dart';
import '../../core/sync/clock.dart';

/// Reactions float up and fade away; with "reduce motion" they only fade.
/// Anonymous: nothing tells who reacted.
class ReactionOverlay extends StatefulWidget {
  const ReactionOverlay({required this.reactions, super.key});

  final Stream<List<Reaction>> reactions;

  @override
  State<ReactionOverlay> createState() => _ReactionOverlayState();
}

class _Floating {
  _Floating(this.reaction, this.x, this.controller);
  final Reaction reaction;
  final double x;
  final AnimationController controller;
}

class _ReactionOverlayState extends State<ReactionOverlay>
    with TickerProviderStateMixin {
  final _random = math.Random();
  final List<_Floating> _floating = [];
  StreamSubscription<List<Reaction>>? _subscription;

  /// At most this many reactions on screen at once.
  static const maxVisible = 24;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(ReactionOverlay old) {
    super.didUpdateWidget(old);
    if (old.reactions != widget.reactions) {
      _subscription?.cancel();
      _listen();
    }
  }

  void _listen() {
    _subscription = widget.reactions.listen((reactions) {
      if (!mounted) return;
      for (final reaction in reactions) {
        if (_floating.length >= maxVisible) break;
        final controller = AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 2600),
        );
        final item = _Floating(
          reaction,
          0.55 + _random.nextDouble() * 0.4,
          controller,
        );
        controller.addStatusListener((status) {
          if (status == AnimationStatus.completed && mounted) {
            setState(() => _floating.remove(item));
            controller.dispose();
          }
        });
        setState(() => _floating.add(item));
        controller.forward();
      }
    });
  }

  @override
  void dispose() {
    _subscription?.cancel();
    for (final item in _floating) {
      item.controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, constraints) => Stack(
          children: [
            for (final item in _floating)
              AnimatedBuilder(
                key: ObjectKey(item),
                animation: item.controller,
                builder: (context, child) {
                  final t = item.controller.value;
                  final rise = still ? 0.15 : 0.15 + 0.6 * t;
                  return Positioned(
                    left: item.x * constraints.maxWidth,
                    bottom: rise * constraints.maxHeight,
                    child: Opacity(
                      opacity: (1 - t).clamp(0.0, 1.0),
                      child: child,
                    ),
                  );
                },
                child: Text(
                  item.reaction.emoji,
                  style: const TextStyle(fontSize: 72),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The last few chat messages in a corner of the TV.
/// The chat on the TV: at most the last [maxEntries] messages, gone once
/// the newest is [visibleFor] old (host clock), back with the next message.
class TvChatCorner extends StatefulWidget {
  const TvChatCorner({required this.game, required this.entries, super.key});

  final GameState game;
  final List<ChatEntry> entries;

  /// Messages shown at most.
  static const maxEntries = 5;

  /// How long the corner stays after the newest message.
  static const visibleFor = Duration(seconds: 5);

  @override
  State<TvChatCorner> createState() => _TvChatCornerState();
}

class _TvChatCornerState extends State<TvChatCorner> {
  Timer? _hide;

  int _now() => HostClock.maybeOf(context)?.call() ?? steadyNowMicros();

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _hide?.cancel();
    final entries = widget.entries;
    if (entries.isEmpty) return const SizedBox.shrink();
    final age = _now() - entries.last.atMicros;
    final rest = TvChatCorner.visibleFor.inMicroseconds - age;
    if (rest <= 0) return const SizedBox.shrink();
    // Hide on time even when nothing else changes on the TV.
    _hide = Timer(Duration(microseconds: rest), () {
      if (mounted) setState(() {});
    });
    final scheme = Theme.of(context).colorScheme;
    final game = widget.game;
    return IgnorePointer(
      child: Container(
        key: const ValueKey('tv-chat-corner'),
        width: 520,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest.withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final entry
                in entries.reversed
                    .take(TvChatCorner.maxEntries)
                    .toList()
                    .reversed)
              Text.rich(
                TextSpan(
                  children: [
                    WidgetSpan(
                      alignment: PlaceholderAlignment.middle,
                      child: PlayerAvatar(entry.playerId, size: 32),
                    ),
                    TextSpan(
                      text: '${entry.name}: ',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: switch (game.teams[entry.teamId]) {
                          final team? => paintedTeamColor(
                            context,
                            team.colorValue,
                          ),
                          null => scheme.primary,
                        },
                      ),
                    ),
                    TextSpan(text: entry.text),
                  ],
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 24),
              ),
          ],
        ),
      ),
    );
  }
}
