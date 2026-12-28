/// The circus at night as a Meme-Party style (#149): the palette of the quiz,
/// memes in a gilded frame with marquee bulbs, the clock as a burning fuse,
/// gold stars for a vote and a shower of them for the winner.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/models/models.dart';
import '../../common/quizmo_theme.dart';
import '../meme_skin.dart';

/// The circus style.
final class CircusSkin extends MemeSkin {
  const CircusSkin();

  @override
  LookStyle get style => LookStyle.circus;
  @override
  String get label => 'Zirkus';
  @override
  IconData get icon => Icons.festival_outlined;
  @override
  bool get plainType => false;

  @override
  ColorScheme scheme(Brightness brightness) => quizmoScheme(brightness);

  @override
  Widget frame(
    BuildContext context,
    Widget child, {
    int seed = 0,
    bool highlight = false,
    double scale = 1,
  }) {
    final colors = QuizmoColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final gold = colors.marquee;
    final corners = BorderRadius.circular(QuizmoRadius.md);
    return CustomPaint(
      foregroundPainter: _Bulbs(
        color: highlight ? scheme.tertiary : gold,
        scale: scale,
      ),
      child: Padding(
        padding: EdgeInsets.all(8 * scale),
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: corners,
            border: Border.all(
              color: highlight ? scheme.tertiary : gold,
              width: (highlight ? 3 : 2) * scale,
            ),
          ),
          child: ClipRRect(borderRadius: corners, child: child),
        ),
      ),
    );
  }

  @override
  Widget clock(
    BuildContext context, {
    required int seconds,
    required int total,
    required bool urgent,
    double scale = 1,
  }) {
    final colors = QuizmoColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    final share = total > 0 ? (seconds / total).clamp(0.0, 1.0) : 0.0;
    return Row(
      children: [
        Expanded(
          child: total > 0
              // A fuse that burns down; the spark sits at its end.
              ? ExcludeSemantics(
                  child: SizedBox(
                    height: 12 * scale,
                    child: CustomPaint(
                      painter: _Fuse(
                        share: share,
                        cord: scheme.outline,
                        spark: urgent ? scheme.tertiary : colors.marquee,
                        scale: scale,
                      ),
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
        SizedBox(width: QuizmoSpace.md * scale),
        MemeClockTime(seconds: seconds, urgent: urgent, scale: scale),
      ],
    );
  }

  @override
  Widget progress(
    BuildContext context, {
    required int done,
    required int total,
    double scale = 1,
  }) {
    final colors = QuizmoColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    // A row of marquee bulbs: one lights up per finished player.
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8 * scale,
      runSpacing: 8 * scale,
      children: [
        for (var index = 0; index < total; index++)
          AnimatedContainer(
            duration: QuizmoMotion.of(context, QuizmoMotion.base),
            width: 14 * scale,
            height: 14 * scale,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: index < done
                  ? colors.marquee
                  : scheme.surfaceContainerHighest,
              border: Border.all(color: scheme.outlineVariant),
            ),
          ),
      ],
    );
  }

  @override
  Duration get enterDuration => const Duration(milliseconds: 520);

  @override
  Widget enter(BuildContext context, double t, Widget child) {
    // The curtain opens: the meme grows into the spotlight.
    final grow = Curves.easeOutBack.transform(t);
    return Opacity(
      opacity: Curves.easeOut.transform(t),
      child: Transform.scale(scale: 0.86 + 0.14 * grow, child: child),
    );
  }

  @override
  void paintFx(
    Canvas canvas,
    Size size, {
    required double t,
    required MemeFxKind kind,
    required ColorScheme scheme,
    required int seed,
  }) {
    final fade = 1 - memePart(t, 0.75, 1, Curves.easeIn);
    final gold = const Color(0xFFFFD23F).withValues(alpha: fade);
    final red = scheme.tertiary.withValues(alpha: fade);
    final centre = size.center(Offset.zero);
    final count = kind == MemeFxKind.winner ? 28 : 7;
    final reach = size.shortestSide * (kind == MemeFxKind.winner ? 0.75 : 0.5);
    for (var index = 0; index < count; index++) {
      final start = memeNoise(seed + index, 1) * 0.25;
      final burst = memePart(t, start, start + 0.6, Curves.easeOutCubic);
      if (burst <= 0) continue;
      final angle = memeNoise(seed + index, 2) * math.pi * 2;
      final distance = reach * (0.4 + 0.6 * memeNoise(seed + index, 3));
      final point =
          centre + Offset(math.cos(angle), math.sin(angle)) * distance * burst;
      final radius =
          (kind == MemeFxKind.winner ? 9.0 : 7.0) *
          (0.6 + 0.6 * memeNoise(seed + index, 4));
      canvas.drawPath(
        memeStar(point, radius, burst * 3 + index),
        Paint()..color = index % 4 == 0 ? red : gold,
      );
    }
  }
}

/// Marquee bulbs along the edge of a frame (still: no chase loop).
class _Bulbs extends CustomPainter {
  const _Bulbs({required this.color, required this.scale});

  final Color color;
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    final gap = 22 * scale;
    final radius = 2.6 * scale;
    final inset = 4 * scale;
    final paint = Paint()..color = color;
    final glow = Paint()
      ..color = color.withValues(alpha: 0.35)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 3 * scale);
    void bulb(Offset at) {
      canvas
        ..drawCircle(at, radius * 1.8, glow)
        ..drawCircle(at, radius, paint);
    }

    final across = math.max(1, (size.width - 2 * inset) ~/ gap);
    final down = math.max(1, (size.height - 2 * inset) ~/ gap);
    for (var i = 0; i <= across; i++) {
      final x = inset + (size.width - 2 * inset) * i / across;
      bulb(Offset(x, inset));
      bulb(Offset(x, size.height - inset));
    }
    for (var i = 1; i < down; i++) {
      final y = inset + (size.height - 2 * inset) * i / down;
      bulb(Offset(inset, y));
      bulb(Offset(size.width - inset, y));
    }
  }

  @override
  bool shouldRepaint(_Bulbs old) => old.color != color || old.scale != scale;
}

/// A fuse burnt down to [share]; a spark glows at its end.
class _Fuse extends CustomPainter {
  const _Fuse({
    required this.share,
    required this.cord,
    required this.spark,
    required this.scale,
  });

  final double share;
  final Color cord;
  final Color spark;
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final end = size.width * share;
    canvas.drawLine(
      Offset(0, y),
      Offset(end, y),
      Paint()
        ..color = cord
        ..strokeWidth = 3 * scale
        ..strokeCap = StrokeCap.round,
    );
    if (share <= 0) return;
    canvas
      ..drawCircle(
        Offset(end, y),
        6 * scale,
        Paint()
          ..color = spark.withValues(alpha: 0.4)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, 4 * scale),
      )
      ..drawCircle(Offset(end, y), 3.5 * scale, Paint()..color = spark);
  }

  @override
  bool shouldRepaint(_Fuse old) =>
      old.share != share || old.spark != spark || old.cord != cord;
}
