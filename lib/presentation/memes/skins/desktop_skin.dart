/// The old desktop: every meme opens in a window with a title bar, the
/// clock is a loading bar of chunks, things appear in steps instead of
/// gliding, a vote pops up little windows and the winner a whole cascade.
library;

import 'package:material_ui/material_ui.dart';

import '../../../core/models/models.dart';
import '../../common/quizmo_theme.dart';
import '../meme_skin.dart';

/// The desktop style.
final class DesktopSkin extends MemeSkin {
  const DesktopSkin();

  @override
  LookStyle get style => LookStyle.desktop;
  @override
  String get label => 'Retro-Desktop';
  @override
  IconData get icon => Icons.desktop_windows_outlined;

  @override
  ColorScheme scheme(Brightness brightness) => brightness == Brightness.dark
      ? memeScheme(
          brightness: brightness,
          surface: const Color(0xFF1B1E25),
          ladder: const [
            Color(0xFF0F1115),
            Color(0xFF272B34),
            Color(0xFF2D323C),
            Color(0xFF353B47),
            Color(0xFF404754),
          ],
          ink: const Color(0xFFECEEF2),
          quiet: const Color(0xFFAAB1BF),
          line: const Color(0xFF7C8596),
          faintLine: const Color(0xFF4A5261),
          primary: const Color(0xFF8AA2FF),
          onPrimary: const Color(0xFF0A1440),
          primaryContainer: const Color(0xFF233069),
          onPrimaryContainer: const Color(0xFFDCE2FF),
          tertiary: const Color(0xFF58D6C9),
          onTertiary: const Color(0xFF00201D),
          tertiaryContainer: const Color(0xFF0E4640),
          onTertiaryContainer: const Color(0xFFC6F4EE),
        )
      : memeScheme(
          brightness: brightness,
          surface: const Color(0xFFC9CED8),
          ladder: const [
            Color(0xFFFFFFFF),
            Color(0xFFECEEF2),
            Color(0xFFE2E5EA),
            Color(0xFFD8DCE3),
            Color(0xFFBFC5D0),
          ],
          ink: const Color(0xFF14161A),
          quiet: const Color(0xFF444B59),
          line: const Color(0xFF5E6676),
          faintLine: const Color(0xFF9AA1AF),
          primary: const Color(0xFF2B4ACB),
          onPrimary: const Color(0xFFFFFFFF),
          primaryContainer: const Color(0xFFD9E0FF),
          onPrimaryContainer: const Color(0xFF0A1A5C),
          tertiary: const Color(0xFF0B7A75),
          onTertiary: const Color(0xFFFFFFFF),
          tertiaryContainer: const Color(0xFFC6F4EE),
          onTertiaryContainer: const Color(0xFF00201D),
        );

  @override
  ThemeData finish(ThemeData theme) {
    final scheme = theme.colorScheme;
    final square = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(2),
    );
    return theme.copyWith(
      cardTheme: theme.cardTheme.copyWith(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(2),
          side: BorderSide(color: scheme.outline, width: 2),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: theme.filledButtonTheme.style?.copyWith(
          shape: WidgetStatePropertyAll(square),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: theme.outlinedButtonTheme.style?.copyWith(
          shape: WidgetStatePropertyAll(square),
          side: WidgetStatePropertyAll(
            BorderSide(color: scheme.outline, width: 2),
          ),
        ),
      ),
    );
  }

  @override
  Widget backdrop(BuildContext context, Widget child) => RepaintBoundary(
    child: CustomPaint(
      painter: _DitherPainter(Theme.of(context).colorScheme.onSurface),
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
    final bar = 22.0 * scale;
    final edge = 2.0 * scale;
    final (fill, ink) = highlight
        ? (scheme.tertiary, scheme.onTertiary)
        : (scheme.primary, scheme.onPrimary);
    final number = (seed.abs() % 99 + 1).toString().padLeft(2, '0');
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border.all(color: scheme.outline, width: edge),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            offset: Offset(4 * scale, 4 * scale),
          ),
        ],
      ),
      child: Padding(
        padding: EdgeInsets.all(edge),
        // The title bar lies over the top padding, so the window is exactly
        // as wide as the picture.
        child: Stack(
          children: [
            Padding(
              padding: EdgeInsets.only(top: bar),
              child: child,
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: bar,
              child: ExcludeSemantics(
                child: ColoredBox(
                  color: fill,
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6 * scale),
                    child: Row(
                      children: [
                        if (highlight) ...[
                          Icon(
                            Icons.emoji_events,
                            size: 14 * scale,
                            color: ink,
                          ),
                          SizedBox(width: 4 * scale),
                        ],
                        Expanded(
                          child: Text(
                            highlight ? 'best_meme.png' : 'meme_$number.png',
                            maxLines: 1,
                            overflow: TextOverflow.clip,
                            softWrap: false,
                            style: TextStyle(
                              fontFamily: QuizmoFonts.body,
                              fontSize: 11 * scale,
                              height: 1.2,
                              fontWeight: FontWeight.w700,
                              color: ink,
                            ),
                          ),
                        ),
                        for (var index = 0; index < 3; index++)
                          Container(
                            width: 9 * scale,
                            height: 9 * scale,
                            margin: EdgeInsetsDirectional.only(
                              start: 4 * scale,
                            ),
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: ink,
                                width: 1.5 * scale,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chunks(
    BuildContext context, {
    required double filled,
    required int chunks,
    required Color color,
    required double scale,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      height: 18 * scale,
      padding: EdgeInsets.all(2 * scale),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        border: Border.all(color: scheme.outline, width: 2 * scale),
      ),
      child: CustomPaint(
        painter: _ChunkPainter(filled: filled, chunks: chunks, color: color),
        child: const SizedBox.expand(),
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
                  child: _chunks(
                    context,
                    filled: (seconds / total).clamp(0.0, 1.0),
                    chunks: 24,
                    color: urgent ? scheme.error : scheme.primary,
                    scale: scale,
                  ),
                )
              : const SizedBox.shrink(),
        ),
        SizedBox(width: QuizmoSpace.md * scale),
        MemeClockTime(
          seconds: seconds,
          urgent: urgent,
          scale: scale,
          style: theme.textTheme.titleLarge,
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
  }) => SizedBox(
    width: (total * 34.0 + 12) * scale,
    child: _chunks(
      context,
      filled: total == 0 ? 0 : done / total,
      chunks: total,
      color: Theme.of(context).colorScheme.tertiary,
      scale: scale,
    ),
  );

  @override
  Duration get enterDuration => const Duration(milliseconds: 360);

  @override
  Widget enter(BuildContext context, double t, Widget child) {
    // A window opens in a few hard steps, nothing glides.
    const steps = 5;
    final step = (t * steps).ceil().clamp(0, steps) / steps;
    return Opacity(
      opacity: step == 0 ? 0 : 1,
      child: Transform.scale(scale: 0.25 + 0.75 * step, child: child),
    );
  }

  @override
  Duration fxDuration(MemeFxKind kind) => kind == MemeFxKind.winner
      ? const Duration(milliseconds: 2000)
      : const Duration(milliseconds: 1000);

  @override
  void paintFx(
    Canvas canvas,
    Size size, {
    required double t,
    required MemeFxKind kind,
    required ColorScheme scheme,
    required int seed,
  }) {
    // All of them close together at the end.
    if (t > 0.86) return;
    final win = kind == MemeFxKind.winner;
    final count = win ? 10 : 3;
    final width = (size.shortestSide * 0.3).clamp(56.0, 220.0);
    final height = width * 0.62;
    final bar = height * 0.24;
    final edge = Paint()
      ..color = scheme.outline
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    for (var index = 0; index < count; index++) {
      // One after the other, each on its own tick.
      if (t < index * (win ? 0.06 : 0.14)) continue;
      final origin = win
          // The cascade: every window a step down and to the side.
          ? Offset(
              size.width * 0.04 + index * (size.width - width) * 0.1,
              size.height * 0.04 + index * (size.height - height) * 0.1,
            )
          : Offset(
              memeNoise(seed + index, 2) * (size.width - width),
              memeNoise(seed + index, 3) * (size.height - height),
            );
      final rect = origin & Size(width, height);
      canvas
        ..drawRect(
          rect.shift(const Offset(4, 4)),
          Paint()..color = Colors.black.withValues(alpha: 0.3),
        )
        ..drawRect(rect, Paint()..color = scheme.surfaceContainerLow)
        ..drawRect(
          Rect.fromLTWH(rect.left, rect.top, rect.width, bar),
          Paint()..color = index.isEven ? scheme.primary : scheme.tertiary,
        )
        ..drawRect(rect, edge);
      // What the window says: a mark and two lines.
      final mark = Offset(
        rect.left + height * 0.3,
        rect.top + bar + height * 0.38,
      );
      canvas.drawPath(
        index.isEven
            ? memeStar(mark, height * 0.17)
            : memeHeart(mark, height * 0.13),
        Paint()..color = index.isEven ? scheme.tertiary : scheme.primary,
      );
      final line = Paint()..color = scheme.onSurfaceVariant;
      for (var row = 0; row < 2; row++) {
        canvas.drawRect(
          Rect.fromLTWH(
            rect.left + height * 0.58,
            rect.top + bar + height * (0.26 + row * 0.2),
            rect.width - height * 0.72 - row * width * 0.14,
            height * 0.07,
          ),
          line,
        );
      }
    }
  }
}

/// The desktop pattern: scattered pixels, like a dithered fill.
class _DitherPainter extends CustomPainter {
  const _DitherPainter(this.ink);
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = ink.withValues(alpha: 0.07);
    const step = 6.0;
    var odd = false;
    for (var y = 0.0; y < size.height; y += step) {
      for (var x = odd ? step / 2 : 0.0; x < size.width; x += step) {
        canvas.drawRect(Rect.fromLTWH(x, y, 1.5, 1.5), paint);
      }
      odd = !odd;
    }
  }

  @override
  bool shouldRepaint(_DitherPainter oldDelegate) => ink != oldDelegate.ink;
}

/// A loading bar: [chunks] blocks, the share [filled] of them drawn.
class _ChunkPainter extends CustomPainter {
  const _ChunkPainter({
    required this.filled,
    required this.chunks,
    required this.color,
  });

  final double filled;
  final int chunks;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (chunks <= 0) return;
    const gap = 2.0;
    final width = (size.width - gap * (chunks - 1)) / chunks;
    final count = (filled * chunks).ceil();
    final paint = Paint()..color = color;
    for (var index = 0; index < count && index < chunks; index++) {
      canvas.drawRect(
        Rect.fromLTWH(index * (width + gap), 0, width, size.height),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_ChunkPainter oldDelegate) =>
      filled != oldDelegate.filled ||
      chunks != oldDelegate.chunks ||
      color != oldDelegate.color;
}
