/// The arcade: neon on black. The clock is an energy bar that loses its
/// blocks, a meme slams into the screen and shakes it, votes throw sparks
/// and the winner sets off a flash and a ring of pixels.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/models/models.dart';
import '../../common/quizmo_theme.dart';
import '../meme_skin.dart';

const Color _magenta = Color(0xFFFF3D9A);
const Color _cyan = Color(0xFF2DE2FF);
const Color _lime = Color(0xFFB6FF3C);

/// The arcade style.
final class ArcadeSkin extends MemeSkin {
  const ArcadeSkin();

  @override
  LookStyle get style => LookStyle.arcade;
  @override
  String get label => 'Arcade';
  @override
  IconData get icon => Icons.videogame_asset_outlined;
  @override
  Brightness? get fixedBrightness => Brightness.dark;
  @override
  bool get plainType => false;

  @override
  ColorScheme scheme(Brightness brightness) => memeScheme(
    brightness: Brightness.dark,
    surface: const Color(0xFF08080F),
    ladder: const [
      Color(0xFF04040A),
      Color(0xFF10101C),
      Color(0xFF151526),
      Color(0xFF1C1C33),
      Color(0xFF262644),
    ],
    ink: const Color(0xFFF4F4FF),
    quiet: const Color(0xFFA9A9D0),
    line: const Color(0xFF6A6AA0),
    faintLine: const Color(0xFF2C2C55),
    primary: _magenta,
    onPrimary: const Color(0xFF24000F),
    primaryContainer: const Color(0xFF4A0F2C),
    onPrimaryContainer: const Color(0xFFFFD8E8),
    tertiary: _cyan,
    onTertiary: const Color(0xFF00232B),
    tertiaryContainer: const Color(0xFF07404C),
    onTertiaryContainer: const Color(0xFFC9F6FF),
  );

  @override
  ThemeData finish(ThemeData theme) {
    final scheme = theme.colorScheme;
    final hard = RoundedRectangleBorder(borderRadius: BorderRadius.circular(4));
    return theme.copyWith(
      cardTheme: theme.cardTheme.copyWith(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(6),
          side: BorderSide(color: scheme.outlineVariant, width: 2),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: theme.filledButtonTheme.style?.copyWith(
          shape: WidgetStatePropertyAll(hard),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: theme.outlinedButtonTheme.style?.copyWith(
          shape: WidgetStatePropertyAll(hard),
          side: WidgetStatePropertyAll(
            BorderSide(color: scheme.tertiary.withValues(alpha: 0.7), width: 2),
          ),
        ),
      ),
    );
  }

  @override
  Widget backdrop(BuildContext context, Widget child) => RepaintBoundary(
    child: CustomPaint(
      foregroundPainter: _ScanlinePainter(
        Theme.of(context).colorScheme.onSurface,
      ),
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
    final corners = BorderRadius.circular(4 * scale);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: corners,
        boxShadow: [
          // The second colour of the tube, a few pixels off.
          BoxShadow(color: _cyan, offset: Offset(5 * scale, 5 * scale)),
          if (highlight)
            BoxShadow(
              color: _lime.withValues(alpha: 0.55),
              blurRadius: 26 * scale,
            ),
        ],
      ),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: corners,
          border: Border.all(
            color: highlight ? _lime : _magenta,
            width: 3 * scale,
          ),
        ),
        // A dark screen behind the picture, so the offset colour never
        // shows through while a picture loads.
        child: ClipRRect(
          borderRadius: corners,
          child: ColoredBox(color: const Color(0xFF04040A), child: child),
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
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Row(
      children: [
        Expanded(
          child: total > 0
              ? ExcludeSemantics(
                  child: CustomPaint(
                    size: Size.fromHeight(14 * scale),
                    painter: _BlockPainter(
                      lit: (seconds / total).clamp(0.0, 1.0),
                      blocks: 20,
                      on: urgent ? scheme.error : _lime,
                      off: scheme.surfaceContainerHighest,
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
          color: _lime,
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
            duration: QuizmoMotion.of(context, QuizmoMotion.fast),
            width: 22 * scale,
            height: 22 * scale,
            decoration: BoxDecoration(
              color: index < done ? _cyan : Colors.transparent,
              border: Border.all(
                color: index < done ? _cyan : scheme.outline,
                width: 2 * scale,
              ),
              boxShadow: [
                if (index < done)
                  BoxShadow(
                    color: _cyan.withValues(alpha: 0.6),
                    blurRadius: 12 * scale,
                  ),
              ],
            ),
          ),
      ],
    );
  }

  @override
  Duration get enterDuration => const Duration(milliseconds: 560);

  @override
  Widget enter(BuildContext context, double t, Widget child) {
    // Slams in from the front, then the screen shakes it off.
    final slam = memePart(t, 0, 0.45, Curves.easeInCubic);
    final shake = memePart(t, 0.45, 1);
    final wobble = t < 0.45 ? 0.0 : math.sin(shake * 34) * 7 * (1 - shake);
    return Opacity(
      opacity: memePart(t, 0, 0.2),
      child: Transform.translate(
        offset: Offset(wobble, -wobble * 0.5),
        child: Transform.scale(scale: 1.45 - 0.45 * slam, child: child),
      ),
    );
  }

  @override
  Duration fxDuration(MemeFxKind kind) => kind == MemeFxKind.winner
      ? const Duration(milliseconds: 1600)
      : const Duration(milliseconds: 800);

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
      // The flash of the hit, then a ring that runs to the edge.
      final flash = 1 - memePart(t, 0, 0.18);
      if (flash > 0) {
        canvas.drawRect(
          Offset.zero & size,
          Paint()..color = Colors.white.withValues(alpha: 0.5 * flash),
        );
      }
      final ring = memePart(t, 0.05, 0.6, Curves.easeOutCubic);
      if (ring > 0 && ring < 1) {
        canvas.drawRect(
          Rect.fromCenter(
            center: centre,
            width: size.width * ring * 1.1,
            height: size.height * ring * 1.1,
          ),
          Paint()
            ..color = _lime.withValues(alpha: 1 - ring)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 6,
        );
      }
    }
    // Sparks: square pixels thrown outwards.
    final count = win ? 56 : 22;
    const colors = [_magenta, _cyan, _lime];
    final pixel = (size.shortestSide * 0.032).clamp(6.0, 20.0);
    for (var index = 0; index < count; index++) {
      final start = win ? memeNoise(seed + index, 2) * 0.25 : 0.0;
      final fly = memePart(t, start, start + 0.7, Curves.easeOutCubic);
      if (fly <= 0 || fly >= 1) continue;
      final angle = memeNoise(seed + index, 3) * math.pi * 2;
      final reach =
          (0.35 + memeNoise(seed + index, 4) * 0.5) * size.longestSide * 0.6;
      final at =
          centre + Offset(math.cos(angle), math.sin(angle)) * reach * fly;
      // Snapped to the grid, so the sparks move like pixels.
      canvas.drawRect(
        Rect.fromLTWH(
          (at.dx / pixel).round() * pixel,
          (at.dy / pixel).round() * pixel,
          pixel,
          pixel,
        ),
        Paint()
          ..color = colors[(seed + index) % colors.length].withValues(
            alpha: 1 - memePart(fly, 0.75, 1),
          ),
      );
    }
  }
}

/// The tube: every fourth line a little lighter.
class _ScanlinePainter extends CustomPainter {
  const _ScanlinePainter(this.ink);
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = ink.withValues(alpha: 0.035)
      ..strokeWidth = 1;
    for (var y = 0.0; y < size.height; y += 4) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(_ScanlinePainter oldDelegate) => ink != oldDelegate.ink;
}

/// A bar of blocks; the share [lit] of them is on, from the start.
class _BlockPainter extends CustomPainter {
  const _BlockPainter({
    required this.lit,
    required this.blocks,
    required this.on,
    required this.off,
  });

  final double lit;
  final int blocks;
  final Color on;
  final Color off;

  @override
  void paint(Canvas canvas, Size size) {
    final gap = size.height * 0.22;
    final width = (size.width - gap * (blocks - 1)) / blocks;
    final count = (lit * blocks).ceil();
    for (var index = 0; index < blocks; index++) {
      canvas.drawRect(
        Rect.fromLTWH(index * (width + gap), 0, width, size.height),
        Paint()..color = index < count ? on : off,
      );
    }
  }

  @override
  bool shouldRepaint(_BlockPainter oldDelegate) =>
      lit != oldDelegate.lit ||
      blocks != oldDelegate.blocks ||
      on != oldDelegate.on ||
      off != oldDelegate.off;
}
