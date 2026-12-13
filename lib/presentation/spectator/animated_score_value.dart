/// A score on the TV that counts to its new value when it changes.
library;

import 'package:flutter/material.dart';

import '../common/quizmo_theme.dart';

/// Shows [points] and makes a change visible: the number counts up or down,
/// and the difference rises (gain, gold) or sinks (loss, error colour) next
/// to it. With "reduce motion" the new value simply stands there.
class AnimatedScoreValue extends StatefulWidget {
  const AnimatedScoreValue({required this.points, this.color, super.key});

  final int points;

  /// Colour of the resting number; the surrounding text colour when `null`.
  final Color? color;

  @override
  State<AnimatedScoreValue> createState() => _AnimatedScoreValueState();
}

class _AnimatedScoreValueState extends State<AnimatedScoreValue>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );
  late double _from = widget.points.toDouble();
  int _change = 0;

  double get _value =>
      _from +
      (widget.points - _from) *
          QuizmoMotion.enter.transform(_controller.value);

  @override
  void didUpdateWidget(AnimatedScoreValue oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.points == widget.points) return;
    if (QuizmoMotion.reduced(context)) {
      _controller.stop();
      _from = widget.points.toDouble();
      _change = 0;
      return;
    }
    final previous = _controller.isAnimating
        ? _from +
              (oldWidget.points - _from) *
                  QuizmoMotion.enter.transform(_controller.value)
        : oldWidget.points.toDouble();
    _from = previous;
    _change = widget.points - oldWidget.points;
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final running = _controller.isAnimating;
        final progress = _controller.value;
        // Strong at the start, gone when the number has arrived.
        final flash = running ? 1 - progress : 0.0;
        final accent = _change > 0 ? scheme.primary : scheme.error;
        return Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            Transform.scale(
              scale: 1 + (_change > 0 ? flash * 0.16 : 0),
              child: Text(
                '${running ? _value.round() : widget.points}',
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  fontSize: 44,
                  height: 1.1,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: flash > 0.1 ? accent : widget.color,
                ),
              ),
            ),
            if (_change != 0 && running)
              Positioned(
                top: _change > 0 ? -12 - 28 * progress : null,
                bottom: _change < 0 ? -12 - 28 * progress : null,
                child: Opacity(
                  opacity: (1 - progress).clamp(0, 1),
                  child: Text(
                    _change > 0 ? '✦ +$_change' : '−${_change.abs()}',
                    style: TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w700,
                      color: accent,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
