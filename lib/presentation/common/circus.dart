/// Circus building blocks shared by every screen: ticket stubs, the striped
/// awning, the spotlight, the bulb frame and the fuse clock.
///
/// All of them are painted (no assets), take their colours from the theme
/// and are decoration: they carry no information a screen reader needs.
/// Nothing here animates without end, so `pumpAndSettle` always returns and
/// an unattended TV does not burn frames; everything stands still when the
/// device asks for reduced motion.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'quizmo_theme.dart';

/// A card cut like an admission ticket: [child], a dashed tear line with a
/// notch on either side, and the [stub] (a code, a number, an action).
///
/// With [Axis.vertical] the stub hangs below, with [Axis.horizontal] it sits
/// at the end. The stub has a fixed extent, so put short content into it.
class TicketCard extends StatelessWidget {
  /// Creates a ticket.
  const TicketCard({
    required this.child,
    required this.stub,
    this.axis = Axis.vertical,
    this.stubExtent = 88,
    this.color,
    this.padding = const EdgeInsets.all(QuizmoSpace.lg),
    super.key,
  });

  /// The main part of the ticket.
  final Widget child;

  /// The part behind the tear line.
  final Widget stub;

  /// Where the stub is: below ([Axis.vertical]) or at the end.
  final Axis axis;

  /// Height (vertical) or width (horizontal) of the stub.
  final double stubExtent;

  /// Fill of the ticket, `surfaceContainerLow` by default.
  final Color? color;

  /// Padding of both parts.
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final vertical = axis == Axis.vertical;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final shape = _TicketShape(
      vertical: vertical,
      stubExtent: stubExtent,
      stubAtStart: !vertical && rtl,
    );
    final body = Padding(padding: padding, child: child);
    final end = Padding(
      padding: padding,
      child: Center(child: stub),
    );
    return CustomPaint(
      foregroundPainter: _TicketOutline(
        shape: shape,
        line: scheme.outlineVariant,
      ),
      child: ClipPath(
        clipper: shape,
        child: ColoredBox(
          color: color ?? scheme.surfaceContainerLow,
          child: vertical
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    body,
                    SizedBox(height: stubExtent, child: end),
                  ],
                )
              : IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: body),
                      SizedBox(width: stubExtent, child: end),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

class _TicketShape extends CustomClipper<Path> {
  const _TicketShape({
    required this.vertical,
    required this.stubExtent,
    required this.stubAtStart,
  });

  final bool vertical;
  final double stubExtent;
  final bool stubAtStart;

  static const double notch = 10;
  static const double corner = QuizmoRadius.md;

  /// Position of the tear line along the main axis.
  double tear(Size size) => vertical
      ? size.height - stubExtent
      : (stubAtStart ? stubExtent : size.width - stubExtent);

  @override
  Path getClip(Size size) {
    final card = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          Offset.zero & size,
          const Radius.circular(corner),
        ),
      );
    final at = tear(size);
    final holes = Path();
    if (vertical) {
      holes
        ..addOval(Rect.fromCircle(center: Offset(0, at), radius: notch))
        ..addOval(
          Rect.fromCircle(center: Offset(size.width, at), radius: notch),
        );
    } else {
      holes
        ..addOval(Rect.fromCircle(center: Offset(at, 0), radius: notch))
        ..addOval(
          Rect.fromCircle(center: Offset(at, size.height), radius: notch),
        );
    }
    return Path.combine(PathOperation.difference, card, holes);
  }

  @override
  bool shouldReclip(_TicketShape oldClipper) =>
      vertical != oldClipper.vertical ||
      stubExtent != oldClipper.stubExtent ||
      stubAtStart != oldClipper.stubAtStart;
}

class _TicketOutline extends CustomPainter {
  const _TicketOutline({required this.shape, required this.line});

  final _TicketShape shape;
  final Color line;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = line
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    canvas.drawPath(shape.getClip(size), stroke);
    // The tear line: short dashes between the two notches.
    final at = shape.tear(size);
    const dash = 6.0;
    const gap = 5.0;
    final length = shape.vertical ? size.width : size.height;
    for (
      var along = _TicketShape.notch + gap;
      along < length - _TicketShape.notch - gap;
      along += dash + gap
    ) {
      final to = math.min(along + dash, length - _TicketShape.notch - gap);
      canvas.drawLine(
        shape.vertical ? Offset(along, at) : Offset(at, along),
        shape.vertical ? Offset(to, at) : Offset(at, to),
        stroke,
      );
    }
  }

  @override
  bool shouldRepaint(_TicketOutline oldDelegate) =>
      line != oldDelegate.line || shape.shouldReclip(oldDelegate.shape);
}

/// The awning of the big top: red and cream stripes with a scalloped edge.
///
/// A thin band for the top of a screen or a card that opens the show. Use
/// it once per screen at most; working screens (dashboard, editor) stay
/// without.
class AwningBand extends StatelessWidget {
  /// Creates an awning as wide as its parent.
  const AwningBand({this.height = 18, this.stripe = 22, super.key});

  /// Height including the scallops.
  final double height;

  /// Width of one stripe (and one scallop).
  final double stripe;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    if (!QuizmoColors.of(context).decorated) return const SizedBox.shrink();
    return ExcludeSemantics(
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: CustomPaint(
          painter: _AwningPainter(
            red: dark ? scheme.tertiary : scheme.tertiary,
            cream: dark ? scheme.onSurface : scheme.surfaceContainerLowest,
            stripe: stripe,
          ),
        ),
      ),
    );
  }
}

class _AwningPainter extends CustomPainter {
  const _AwningPainter({
    required this.red,
    required this.cream,
    required this.stripe,
  });

  final Color red;
  final Color cream;
  final double stripe;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = stripe / 2;
    final flat = math.max(0.0, size.height - radius);
    final count = (size.width / stripe).ceil();
    canvas
      ..save()
      ..clipRect(Offset.zero & size);
    for (var index = 0; index < count; index++) {
      final left = index * stripe;
      final paint = Paint()..color = index.isEven ? red : cream;
      canvas
        ..drawRect(Rect.fromLTWH(left, 0, stripe, flat), paint)
        ..drawCircle(Offset(left + radius, flat), radius, paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_AwningPainter oldDelegate) =>
      red != oldDelegate.red ||
      cream != oldDelegate.cream ||
      stripe != oldDelegate.stripe;
}

/// A cone of light from above behind [child]: for the one thing on stage
/// (the leader, the winner). Fades in once.
class Spotlight extends StatelessWidget {
  /// Puts [child] into the light.
  const Spotlight({
    required this.child,
    this.color,
    this.lit = true,
    super.key,
  });

  /// What stands in the light.
  final Widget child;

  /// Colour of the light, the brand gold by default.
  final Color? color;

  /// Whether the light is on.
  final bool lit;

  @override
  Widget build(BuildContext context) {
    if (!QuizmoColors.of(context).decorated) return child;
    final light = color ?? QuizmoColors.of(context).stageGlow;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: lit ? 1 : 0),
      duration: QuizmoMotion.of(context, QuizmoMotion.slow),
      curve: QuizmoMotion.enter,
      builder: (context, value, child) => CustomPaint(
        painter: _SpotlightPainter(color: light, strength: value),
        child: child,
      ),
      child: child,
    );
  }
}

class _SpotlightPainter extends CustomPainter {
  const _SpotlightPainter({required this.color, required this.strength});

  final Color color;
  final double strength;

  @override
  void paint(Canvas canvas, Size size) {
    if (strength == 0 || size.isEmpty) return;
    // A trapezoid: narrow where the lamp hangs, wide on the floor.
    final cone = Path()
      ..moveTo(size.width * 0.42, 0)
      ..lineTo(size.width * 0.58, 0)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(
      cone,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            color.withValues(alpha: 0.30 * strength),
            color.withValues(alpha: 0.04 * strength),
          ],
        ).createShader(Offset.zero & size),
    );
  }

  @override
  bool shouldRepaint(_SpotlightPainter oldDelegate) =>
      color != oldDelegate.color || strength != oldDelegate.strength;
}

/// Marquee bulbs around [child], like the frame of a show sign.
///
/// The bulbs stand still (every other one lit). With [chaseFor] they chase
/// around the frame for that long after appearing, or after [chaseKey]
/// changes, and then stand still again: never an endless loop.
class MarqueeFrame extends StatefulWidget {
  /// Frames [child] with bulbs.
  const MarqueeFrame({
    required this.child,
    this.bulb = 8,
    this.gap = 16,
    this.inset = 14,
    this.radius = QuizmoRadius.lg,
    this.color,
    this.chaseFor = Duration.zero,
    this.chaseKey,
    super.key,
  });

  /// What the frame surrounds.
  final Widget child;

  /// Diameter of a bulb.
  final double bulb;

  /// Wanted space between bulbs (adjusted so they close the loop evenly).
  final double gap;

  /// Distance of [child] from the outer edge; the bulbs sit in its middle.
  final double inset;

  /// Corner radius of the bulb track.
  final double radius;

  /// Colour of the lit bulbs, the brand gold by default.
  final Color? color;

  /// How long the bulbs chase after appearing; zero keeps them still.
  final Duration chaseFor;

  /// Restarts the chase when it changes (a new winner, a new buzz).
  final Object? chaseKey;

  @override
  State<MarqueeFrame> createState() => _MarqueeFrameState();
}

class _MarqueeFrameState extends State<MarqueeFrame> {
  static const Duration _step = Duration(milliseconds: 220);
  Timer? _timer;
  int _phase = 0;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _chase();
    }
  }

  @override
  void didUpdateWidget(MarqueeFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chaseKey != widget.chaseKey) _chase();
  }

  void _chase() {
    _timer?.cancel();
    _timer = null;
    if (widget.chaseFor <= Duration.zero || QuizmoMotion.reduced(context)) {
      return;
    }
    var left = widget.chaseFor.inMilliseconds ~/ _step.inMilliseconds;
    _timer = Timer.periodic(_step, (timer) {
      if (!mounted || left <= 0) {
        timer.cancel();
        if (mounted) setState(() => _phase = 0);
        return;
      }
      left--;
      setState(() => _phase++);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (!QuizmoColors.of(context).decorated) {
      // Without bulbs the frame is one quiet line in the accent colour.
      return DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(widget.radius),
          border: Border.all(
            color: widget.color ?? QuizmoColors.of(context).marquee,
            width: 2,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(QuizmoSpace.sm),
          child: widget.child,
        ),
      );
    }
    return CustomPaint(
      painter: _FramePainter(
        lit: widget.color ?? QuizmoColors.of(context).stageGlow,
        dim: scheme.outlineVariant,
        bulb: widget.bulb,
        gap: widget.gap,
        inset: widget.inset,
        radius: widget.radius,
        phase: _phase,
      ),
      child: Padding(
        padding: EdgeInsets.all(widget.inset),
        child: widget.child,
      ),
    );
  }
}

class _FramePainter extends CustomPainter {
  const _FramePainter({
    required this.lit,
    required this.dim,
    required this.bulb,
    required this.gap,
    required this.inset,
    required this.radius,
    required this.phase,
  });

  final Color lit;
  final Color dim;
  final double bulb;
  final double gap;
  final double inset;
  final double radius;
  final int phase;

  @override
  void paint(Canvas canvas, Size size) {
    final track = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(inset / 2),
          Radius.circular(radius),
        ),
      );
    final metric = track.computeMetrics().firstOrNull;
    if (metric == null || metric.length <= 0) return;
    // An even number of bulbs, so the lit / dark pattern closes the loop.
    var count = (metric.length / (bulb + gap)).floor();
    if (count.isOdd) count--;
    if (count < 2) return;
    final step = metric.length / count;
    final halo = Paint()..color = lit.withValues(alpha: 0.22);
    final on = Paint()..color = lit;
    final off = Paint()..color = dim;
    for (var index = 0; index < count; index++) {
      final at = metric.getTangentForOffset(index * step)?.position;
      if (at == null) continue;
      if ((index + phase).isEven) {
        canvas
          ..drawCircle(at, bulb, halo)
          ..drawCircle(at, bulb / 2, on);
      } else {
        canvas.drawCircle(at, bulb / 2, off);
      }
    }
  }

  @override
  bool shouldRepaint(_FramePainter oldDelegate) =>
      phase != oldDelegate.phase ||
      lit != oldDelegate.lit ||
      dim != oldDelegate.dim ||
      bulb != oldDelegate.bulb ||
      gap != oldDelegate.gap ||
      inset != oldDelegate.inset ||
      radius != oldDelegate.radius;
}

/// The answer clock as a burning fuse: a cord that shortens from both ends
/// towards the middle, with a spark on either end.
///
/// The same shape on phone, TV and host. It only draws [remaining] (1 = all
/// the time left, 0 = burnt down); the number next to it stays the text
/// alternative. [urgent] switches from gold to the red accent.
class FuseBar extends StatelessWidget {
  /// Creates a fuse.
  const FuseBar({
    required this.remaining,
    this.urgent = false,
    this.height = 10,
    super.key,
  });

  /// Share of the time that is left, 0 to 1.
  final double remaining;

  /// Whether the last seconds run.
  final bool urgent;

  /// Thickness of the cord; the sparks are twice as high.
  final double height;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (!QuizmoColors.of(context).decorated) {
      return ExcludeSemantics(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(QuizmoRadius.pill),
          child: LinearProgressIndicator(
            value: remaining.clamp(0.0, 1.0),
            minHeight: height / 2,
            color: urgent ? scheme.tertiary : scheme.primary,
            backgroundColor: scheme.surfaceContainerHighest,
          ),
        ),
      );
    }
    return ExcludeSemantics(
      child: SizedBox(
        height: height * 2,
        width: double.infinity,
        child: CustomPaint(
          painter: _FusePainter(
            remaining: remaining.clamp(0.0, 1.0),
            cord: urgent ? scheme.tertiary : scheme.primary,
            spark: urgent ? scheme.onTertiaryContainer : scheme.onSurface,
            ash: scheme.surfaceContainerHighest,
            height: height,
          ),
        ),
      ),
    );
  }
}

class _FusePainter extends CustomPainter {
  const _FusePainter({
    required this.remaining,
    required this.cord,
    required this.spark,
    required this.ash,
    required this.height,
  });

  final double remaining;
  final Color cord;
  final Color spark;
  final Color ash;
  final double height;

  @override
  void paint(Canvas canvas, Size size) {
    final middle = size.height / 2;
    final round = Radius.circular(height / 2);
    canvas.drawRRect(
      RRect.fromLTRBR(
        0,
        middle - height / 2,
        size.width,
        middle + height / 2,
        round,
      ),
      Paint()..color = ash,
    );
    if (remaining <= 0) return;
    final half = size.width / 2 * remaining;
    final left = size.width / 2 - half;
    final right = size.width / 2 + half;
    canvas.drawRRect(
      RRect.fromLTRBR(
        left,
        middle - height / 2,
        right,
        middle + height / 2,
        round,
      ),
      Paint()..color = cord,
    );
    if (remaining >= 1) return;
    final glow = Paint()..color = cord.withValues(alpha: 0.35);
    final core = Paint()..color = spark;
    for (final x in [left, right]) {
      canvas
        ..drawCircle(Offset(x, middle), height, glow)
        ..drawCircle(Offset(x, middle), height * 0.45, core);
    }
  }

  @override
  bool shouldRepaint(_FusePainter oldDelegate) =>
      remaining != oldDelegate.remaining ||
      cord != oldDelegate.cord ||
      spark != oldDelegate.spark ||
      ash != oldDelegate.ash ||
      height != oldDelegate.height;
}
