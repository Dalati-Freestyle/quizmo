/// The comic: panels with thick outlines on halftone dots. A meme pops in
/// with a "pow", votes burst into spiky stars and the winner gets speed
/// lines from every side.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/models/models.dart';
import '../../common/quizmo_theme.dart';
import '../meme_skin.dart';

const Color _ink = Color(0xFF14121F);
const List<Color> _pops = [
  Color(0xFFFFD23F),
  Color(0xFFFF5D73),
  Color(0xFF3FA7FF),
  Color(0xFFFFFFFF),
];

/// A spiky burst with [points] tips around [centre].
Path _burst(Offset centre, double radius, int points, [double turn = 0]) {
  final path = Path();
  for (var index = 0; index < points * 2; index++) {
    final r = index.isEven ? radius : radius * 0.68;
    final angle = turn + index * math.pi / points;
    final point = centre + Offset(math.cos(angle), math.sin(angle)) * r;
    index == 0
        ? path.moveTo(point.dx, point.dy)
        : path.lineTo(point.dx, point.dy);
  }
  return path..close();
}

/// The comic style.
final class ComicSkin extends MemeSkin {
  const ComicSkin();

  @override
  LookStyle get style => LookStyle.comic;
  @override
  String get label => 'Comic';
  @override
  IconData get icon => Icons.auto_awesome;
  @override
  bool get plainType => false;

  @override
  ColorScheme scheme(Brightness brightness) => brightness == Brightness.dark
      ? memeScheme(
          brightness: brightness,
          surface: const Color(0xFF1A1830),
          ladder: const [
            Color(0xFF100F1F),
            Color(0xFF232142),
            Color(0xFF2A2850),
            Color(0xFF33305F),
            Color(0xFF3D3A70),
          ],
          ink: const Color(0xFFFFF8E0),
          quiet: const Color(0xFFC2BEDD),
          line: const Color(0xFFFFF8E0),
          faintLine: const Color(0xFF4A4780),
          primary: const Color(0xFFFF5D73),
          onPrimary: _ink,
          primaryContainer: const Color(0xFF5A1422),
          onPrimaryContainer: const Color(0xFFFFD9DE),
          tertiary: const Color(0xFFFFD23F),
          onTertiary: _ink,
          tertiaryContainer: const Color(0xFF5A4A00),
          onTertiaryContainer: const Color(0xFFFFF0B8),
        )
      : memeScheme(
          brightness: brightness,
          surface: const Color(0xFFFFF6D6),
          ladder: const [
            Color(0xFFFFFFFF),
            Color(0xFFFFFDF2),
            Color(0xFFFFF1BF),
            Color(0xFFFFE99A),
            Color(0xFFFFDF70),
          ],
          ink: _ink,
          quiet: const Color(0xFF4A4660),
          line: _ink,
          faintLine: const Color(0xFF8A86A0),
          primary: const Color(0xFFD62839),
          onPrimary: const Color(0xFFFFFFFF),
          primaryContainer: const Color(0xFFFFD9DC),
          onPrimaryContainer: const Color(0xFF5A0A12),
          tertiary: const Color(0xFF1D6FE0),
          onTertiary: const Color(0xFFFFFFFF),
          tertiaryContainer: const Color(0xFFD6E6FF),
          onTertiaryContainer: const Color(0xFF062A5E),
        );

  @override
  ThemeData finish(ThemeData theme) {
    final scheme = theme.colorScheme;
    final panel = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(6),
    );
    return theme.copyWith(
      cardTheme: theme.cardTheme.copyWith(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(6),
          side: BorderSide(color: scheme.outline, width: 2.5),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: theme.filledButtonTheme.style?.copyWith(
          shape: WidgetStatePropertyAll(
            panel.copyWith(side: BorderSide(color: scheme.outline, width: 2.5)),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: theme.outlinedButtonTheme.style?.copyWith(
          shape: WidgetStatePropertyAll(panel),
          side: WidgetStatePropertyAll(
            BorderSide(color: scheme.outline, width: 2.5),
          ),
        ),
      ),
    );
  }

  @override
  Widget backdrop(BuildContext context, Widget child) => RepaintBoundary(
    child: CustomPaint(
      painter: _HalftonePainter(Theme.of(context).colorScheme.onSurface),
      child: child,
    ),
  );

  @override
  Widget frame(
    BuildContext context,
    Widget child, {
    int seed = 0,
    bool highlight = false,
    double scale = 1,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final outline = dark ? const Color(0xFFFFF8E0) : _ink;
    final tilt = (memeNoise(seed, 1) - 0.5) * 0.035;
    return Transform.rotate(
      angle: tilt,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: outline, width: 4 * scale),
              boxShadow: [
                BoxShadow(
                  color: highlight ? scheme.tertiary : Colors.black,
                  offset: Offset(6 * scale, 6 * scale),
                ),
              ],
            ),
            child: Padding(padding: EdgeInsets.all(4 * scale), child: child),
          ),
          if (highlight)
            PositionedDirectional(
              bottom: -22 * scale,
              end: -18 * scale,
              child: ExcludeSemantics(
                child: SizedBox.square(
                  dimension: 58 * scale,
                  child: CustomPaint(
                    painter: _BadgePainter(
                      fill: scheme.tertiary,
                      outline: _ink,
                    ),
                    child: Icon(
                      Icons.emoji_events,
                      size: 24 * scale,
                      color: scheme.onTertiary,
                    ),
                  ),
                ),
              ),
            ),
        ],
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
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Row(
      children: [
        Expanded(
          child: total > 0
              ? ExcludeSemantics(
                  child: Container(
                    height: 16 * scale,
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerLowest,
                      border: Border.all(
                        color: scheme.outline,
                        width: 2.5 * scale,
                      ),
                      borderRadius: BorderRadius.circular(4 * scale),
                    ),
                    alignment: AlignmentDirectional.centerStart,
                    child: FractionallySizedBox(
                      widthFactor: (seconds / total).clamp(0.0, 1.0),
                      heightFactor: 1,
                      child: ColoredBox(
                        color: urgent ? scheme.error : scheme.tertiary,
                      ),
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
        SizedBox(width: QuizmoSpace.md * scale),
        MemeClockTime(
          seconds: seconds,
          urgent: urgent,
          scale: scale * 1.15,
          style: theme.textTheme.displaySmall,
        ),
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
    final scheme = Theme.of(context).colorScheme;
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8 * scale,
      runSpacing: 8 * scale,
      children: [
        for (var index = 0; index < total; index++)
          AnimatedContainer(
            duration: QuizmoMotion.of(context, QuizmoMotion.base),
            curve: Curves.easeOutBack,
            width: 26 * scale,
            height: 26 * scale,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: index < done ? scheme.primary : scheme.surfaceContainerLow,
              shape: BoxShape.circle,
              border: Border.all(color: scheme.outline, width: 2.5 * scale),
            ),
            child: index < done
                ? Icon(
                    Icons.priority_high,
                    size: 16 * scale,
                    color: scheme.onPrimary,
                  )
                : null,
          ),
      ],
    );
  }

  @override
  Duration get enterDuration => const Duration(milliseconds: 460);

  @override
  Widget enter(BuildContext context, double t, Widget child) {
    // Pow: out of nothing, a little too big, back into the panel.
    final pop = Curves.elasticOut.transform(t);
    return Opacity(
      opacity: memePart(t, 0, 0.15),
      child: Transform.rotate(
        angle: -0.14 * (1 - Curves.easeOutCubic.transform(t)),
        child: Transform.scale(scale: 0.2 + 0.8 * pop, child: child),
      ),
    );
  }

  @override
  Duration fxDuration(MemeFxKind kind) => kind == MemeFxKind.winner
      ? const Duration(milliseconds: 1700)
      : const Duration(milliseconds: 900);

  @override
  void paintFx(
    Canvas canvas,
    Size size, {
    required double t,
    required MemeFxKind kind,
    required ColorScheme scheme,
    required int seed,
  }) {
    final centre = size.center(Offset.zero);
    final win = kind == MemeFxKind.winner;
    if (win) {
      // Speed lines from every side towards the middle.
      final fade = 1 - memePart(t, 0.5, 1);
      final draw = memePart(t, 0, 0.35, Curves.easeOutCubic);
      final paint = Paint()
        ..color = _ink.withValues(alpha: 0.5 * fade)
        ..strokeCap = StrokeCap.round;
      for (var index = 0; index < 36; index++) {
        final angle = index * math.pi * 2 / 36 + memeNoise(seed + index) * 0.12;
        final direction = Offset(math.cos(angle), math.sin(angle));
        final outer = size.longestSide * 0.72;
        final inner =
            outer * (1 - draw * (0.25 + memeNoise(seed + index, 2) * 0.3));
        canvas.drawLine(
          centre + direction * outer,
          centre + direction * inner,
          paint..strokeWidth = 2 + memeNoise(seed + index, 3) * 5,
        );
      }
    }
    // Bursts pop up and shrink away.
    final count = win ? 12 : 4;
    final outline = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;
    for (var index = 0; index < count; index++) {
      final start = memeNoise(seed + index, 4) * (win ? 0.45 : 0.25);
      final pop = memePart(t, start, start + 0.22, Curves.easeOutBack);
      if (pop <= 0) continue;
      final gone = memePart(t, start + 0.4, start + 0.55);
      if (gone >= 1) continue;
      final at = Offset(
        (0.06 + memeNoise(seed + index, 5) * 0.88) * size.width,
        (0.06 + memeNoise(seed + index, 6) * 0.88) * size.height,
      );
      final radius =
          (size.shortestSide * 0.09).clamp(14.0, 64.0) *
          (0.6 + memeNoise(seed + index, 7) * 0.7) *
          pop *
          (1 - gone);
      final shape = _burst(
        at,
        radius,
        8 + index % 4,
        memeNoise(seed + index, 8),
      );
      canvas
        ..drawPath(shape, Paint()..color = _pops[(seed + index) % _pops.length])
        ..drawPath(
          shape,
          outline
            ..color = _ink
            ..strokeWidth = (radius * 0.09).clamp(1.5, 5.0),
        );
    }
  }
}

/// Halftone: dots that grow towards the lower corner.
class _HalftonePainter extends CustomPainter {
  const _HalftonePainter(this.ink);
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = ink.withValues(alpha: 0.07);
    const step = 14.0;
    var odd = false;
    for (var y = step / 2; y < size.height; y += step * 0.87) {
      for (var x = odd ? step : step / 2; x < size.width; x += step) {
        final weight = (x / size.width + y / size.height) / 2;
        canvas.drawCircle(Offset(x, y), 0.8 + weight * 3.6, paint);
      }
      odd = !odd;
    }
  }

  @override
  bool shouldRepaint(_HalftonePainter oldDelegate) => ink != oldDelegate.ink;
}

/// The burst behind the cup of the best meme.
class _BadgePainter extends CustomPainter {
  const _BadgePainter({required this.fill, required this.outline});
  final Color fill;
  final Color outline;

  @override
  void paint(Canvas canvas, Size size) {
    final shape = _burst(size.center(Offset.zero), size.width / 2, 12, 0.2);
    canvas
      ..drawPath(shape, Paint()..color = fill)
      ..drawPath(
        shape,
        Paint()
          ..color = outline
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = size.width * 0.06,
      );
  }

  @override
  bool shouldRepaint(_BadgePainter oldDelegate) =>
      fill != oldDelegate.fill || outline != oldDelegate.outline;
}
