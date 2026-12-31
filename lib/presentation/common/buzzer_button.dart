/// The latency critical buzzer control.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';

import 'package:flutter/services.dart';

import 'quizmo_theme.dart';

/// Visual and functional state of a [BuzzerButton].
enum BuzzerMode {
  /// Armed and waiting for a press.
  ready,

  /// This client already buzzed and is waiting for the host.
  submitted,

  /// This client owns the floor.
  won,

  /// Somebody else owns the floor, or the round is closed.
  locked,
}

/// A large press target bound to [Listener.onPointerDown].
///
/// ## Why `onPointerDown` and not `onTap`
///
/// `GestureDetector.onTap` only fires once the gesture arena has decided that
/// the pointer sequence is a tap, which costs at least the pointer-up event and
/// can cost far more when an ancestor scrollable competes for the gesture. In a
/// buzzer race those tens of milliseconds are the whole game, so the press is
/// taken from the raw pointer event and timestamped immediately
/// (architecture: "Buzzer Responsiveness").
class BuzzerButton extends StatefulWidget {
  /// Creates a buzzer.
  const BuzzerButton({
    required this.onPressed,
    this.mode = BuzzerMode.ready,
    this.label = 'BUZZ',
    this.hint,
    this.quiet = false,
    this.autofocus = false,
    super.key,
  });

  /// Takes the keyboard focus when nothing else has it.
  final bool autofocus;

  /// Invoked synchronously on pointer down while [mode] is [BuzzerMode.ready].
  final VoidCallback onPressed;

  /// Current visual and functional state.
  final BuzzerMode mode;

  /// Text rendered in the centre.
  final String label;

  /// Optional secondary line below [label].
  final String? hint;

  /// Looks unlit although it takes presses: before the signal of a duel
  /// (#234), where a press is a false start.
  final bool quiet;

  @override
  State<BuzzerButton> createState() => _BuzzerButtonState();
}

class _BuzzerButtonState extends State<BuzzerButton>
    with SingleTickerProviderStateMixin {
  /// Width of the housing ring around the cap.
  static const double _housing = 14;

  bool _isDown = false;
  bool _focused = false;

  /// Lights the bulbs around the cap one after the other when the buzzer
  /// is armed, once; then they stand lit.
  late final AnimationController _bulbs = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _arm(from: null);
  }

  @override
  void didUpdateWidget(BuzzerButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    _arm(from: oldWidget.mode);
  }

  void _arm({required BuzzerMode? from}) {
    if (widget.mode != BuzzerMode.ready) {
      _bulbs.value = 1;
    } else if (QuizmoMotion.reduced(context)) {
      _bulbs.value = 1;
    } else if (from != BuzzerMode.ready && !_bulbs.isAnimating) {
      if (from == null && _bulbs.value == 1) return;
      _bulbs.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _bulbs.dispose();
    super.dispose();
  }

  /// Space or Enter on a focused buzzer, and the activation of a screen
  /// reader (#12): the same press as a touch, without the pointer.
  void _press() {
    if (widget.mode != BuzzerMode.ready) return;
    widget.onPressed();
    unawaited(HapticFeedback.heavyImpact());
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.space ||
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      _press();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (widget.mode != BuzzerMode.ready) return;
    setState(() => _isDown = true);
    // Fire before any awaits or animations so nothing delays the timestamp.
    widget.onPressed();
    unawaited(HapticFeedback.heavyImpact());
  }

  void _release([PointerEvent? _]) {
    if (!_isDown) return;
    setState(() => _isDown = false);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = QuizmoColors.of(context);
    final ready = widget.mode == BuzzerMode.ready;
    final look = widget.quiet && ready ? BuzzerMode.submitted : widget.mode;
    // Marquee gold, the same in both themes.
    final dark = scheme.brightness == Brightness.dark;
    final gold = colors.marquee;
    final onGold = colors.onMarquee;
    // The cap of the buzzer: gold while armed (the one thing in the room
    // nobody may miss), green for the floor, quiet surfaces otherwise.
    final (cap, foreground, rim, bulb, icon) = switch (look) {
      BuzzerMode.ready => (
        gold,
        onGold,
        dark ? scheme.outlineVariant : scheme.outline,
        dark ? gold : scheme.primary,
        Icons.touch_app,
      ),
      BuzzerMode.submitted => (
        scheme.surfaceContainerHighest,
        scheme.onSurface,
        dark ? gold : scheme.primary,
        scheme.outline,
        Icons.hourglass_top,
      ),
      BuzzerMode.won => (
        colors.successContainer,
        colors.onSuccessContainer,
        colors.success,
        colors.success,
        Icons.emoji_events,
      ),
      BuzzerMode.locked => (
        scheme.surfaceContainer,
        scheme.onSurfaceVariant,
        scheme.outlineVariant,
        scheme.outlineVariant,
        Icons.lock_outline,
      ),
    };
    // Pressed: the cap sinks into its housing and darkens.
    final capColor = _isDown
        ? Color.alphaBlend(scheme.scrim.withValues(alpha: 0.18), cap)
        : cap;

    return Semantics(
      button: true,
      enabled: ready,
      label: context.tr(widget.label),
      value: widget.hint,
      onTap: ready ? _press : null,
      child: Focus(
        autofocus: widget.autofocus,
        onKeyEvent: _onKey,
        onFocusChange: (focused) => setState(() => _focused = focused),
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _handlePointerDown,
          onPointerUp: _release,
          onPointerCancel: _release,
          child: AnimatedContainer(
            duration: QuizmoMotion.of(context, QuizmoMotion.base),
            constraints: const BoxConstraints(minHeight: 180),
            // The housing: a ring around the cap that carries the bulbs,
            // the state (queued, floor) and the keyboard focus ring.
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              shape: BoxShape.circle,
              border: _focused
                  ? Border.all(color: scheme.primary, width: 6)
                  : Border.all(
                      color: rim,
                      width: widget.mode == BuzzerMode.locked ? 1 : 3,
                    ),
            ),
            foregroundDecoration: _BulbRing(
              lit: bulb,
              dim: scheme.outlineVariant,
              progress: _bulbs,
              track: _housing / 2,
            ),
            padding: const EdgeInsets.all(_housing),
            child: AnimatedScale(
              scale: _isDown ? 0.94 : 1,
              duration: QuizmoMotion.of(
                context,
                const Duration(milliseconds: 80),
              ),
              child: AnimatedContainer(
                duration: QuizmoMotion.of(context, QuizmoMotion.fast),
                decoration: BoxDecoration(
                  color: capColor,
                  shape: BoxShape.circle,
                ),
                // A circle only offers its inner square to the content.
                padding: const EdgeInsets.all(QuizmoSpace.lg),
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(icon, size: ready ? 32 : 36, color: foreground),
                        const SizedBox(height: QuizmoSpace.xs),
                        Text(
                          context.tr(widget.label),
                          // One word on one line: it shrinks, never wraps.
                          maxLines: 1,
                          softWrap: false,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontFamily: QuizmoFonts.display,
                            color: foreground,
                            fontSize: ready ? 44 : 26,
                            height: 1,
                            fontWeight: FontWeight.w800,
                            letterSpacing: ready ? 1 : 2,
                          ),
                        ),
                        if (widget.hint case final hint?) ...[
                          const SizedBox(height: QuizmoSpace.sm),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 200),
                            child: Text(
                              hint,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: foreground,
                                fontSize: 15,
                                height: 1.2,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The bulbs on the housing: [progress] lights them one after the other.
class _BulbRing extends Decoration {
  const _BulbRing({
    required this.lit,
    required this.dim,
    required this.progress,
    required this.track,
  });

  final Color lit;
  final Color dim;
  final Animation<double> progress;

  /// Distance of the bulbs from the outer edge.
  final double track;

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) =>
      _BulbRingPainter(this, onChanged);
}

class _BulbRingPainter extends BoxPainter {
  _BulbRingPainter(this.ring, VoidCallback? onChanged) : super(onChanged) {
    if (onChanged != null) ring.progress.addListener(onChanged);
  }

  final _BulbRing ring;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final size = configuration.size;
    if (size == null) return;
    final center = offset + size.center(Offset.zero);
    final radius = size.shortestSide / 2 - ring.track;
    if (radius <= 0) return;
    // About one bulb every 26 px, an even number between 8 and 24.
    final count = ((2 * math.pi * radius / 26).round().clamp(8, 24) ~/ 2) * 2;
    final on = (ring.progress.value * count).floor();
    final lit = Paint()..color = ring.lit;
    final dim = Paint()..color = ring.dim;
    for (var index = 0; index < count; index++) {
      // Starts at the top and runs clockwise.
      final angle = -math.pi / 2 + 2 * math.pi * index / count;
      canvas.drawCircle(
        center + Offset(math.cos(angle), math.sin(angle)) * radius,
        3,
        index < on ? lit : dim,
      );
    }
  }

  @override
  void dispose() {
    if (onChanged != null) ring.progress.removeListener(onChanged!);
    super.dispose();
  }
}
