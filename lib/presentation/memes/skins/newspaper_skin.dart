/// The front page: ink on paper. A meme spins in like a headline in an old
/// film, the clock is a rule that runs out, votes leave ink stars and the
/// winner gets the rays of an extra edition.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/models/models.dart';
import '../../common/quizmo_theme.dart';
import '../meme_skin.dart';

const Color _ink = Color(0xFF15130F);
const Color _red = Color(0xFFB3261E);

/// The newspaper style.
final class NewspaperSkin extends MemeSkin {
  const NewspaperSkin();

  @override
  LookStyle get style => LookStyle.newspaper;
  @override
  String get label => 'Titelseite';
  @override
  IconData get icon => Icons.newspaper;
  @override
  Brightness? get fixedBrightness => Brightness.light;
  @override
  bool get plainType => false;

  @override
  ColorScheme scheme(Brightness brightness) => memeScheme(
    brightness: Brightness.light,
    surface: const Color(0xFFF4EFE4),
    ladder: const [
      Color(0xFFFFFDF7),
      Color(0xFFFBF7EE),
      Color(0xFFF0EADC),
      Color(0xFFE8E1D0),
      Color(0xFFDDD5C2),
    ],
    ink: _ink,
    quiet: const Color(0xFF55504A),
    line: const Color(0xFF3A362F),
    faintLine: const Color(0xFFC9C0AD),
    primary: _red,
    onPrimary: const Color(0xFFFFFFFF),
    primaryContainer: const Color(0xFFF6D9D4),
    onPrimaryContainer: const Color(0xFF4A0A06),
    tertiary: _ink,
    onTertiary: const Color(0xFFF4EFE4),
    tertiaryContainer: const Color(0xFFDDD5C2),
    onTertiaryContainer: _ink,
  );

  @override
  ThemeData finish(ThemeData theme) {
    const square = RoundedRectangleBorder();
    return theme.copyWith(
      cardTheme: theme.cardTheme.copyWith(
        shape: const RoundedRectangleBorder(
          side: BorderSide(color: _ink, width: 1.5),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: theme.filledButtonTheme.style?.copyWith(
          shape: const WidgetStatePropertyAll(square),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: theme.outlinedButtonTheme.style?.copyWith(
          shape: const WidgetStatePropertyAll(square),
          side: const WidgetStatePropertyAll(
            BorderSide(color: _ink, width: 1.5),
          ),
        ),
      ),
    );
  }

  @override
  Widget backdrop(BuildContext context, Widget child) => RepaintBoundary(
    child: CustomPaint(painter: const _ColumnPainter(), child: child),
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
    return Stack(
      clipBehavior: Clip.none,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLowest,
            border: Border.all(color: _ink, width: 2 * scale),
          ),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              5 * scale,
              5 * scale,
              5 * scale,
              16 * scale,
            ),
            child: child,
          ),
        ),
        // The caption under the picture: two lines of print.
        Positioned(
          left: 7 * scale,
          right: 7 * scale,
          bottom: 5 * scale,
          height: 7 * scale,
          child: ExcludeSemantics(
            child: CustomPaint(painter: _CaptionPainter(seed)),
          ),
        ),
        if (highlight)
          // The banner of the top story.
          PositionedDirectional(
            top: -9 * scale,
            start: 10 * scale,
            child: ExcludeSemantics(
              child: Container(
                color: scheme.primary,
                padding: EdgeInsets.symmetric(
                  horizontal: 7 * scale,
                  vertical: 3 * scale,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var index = 0; index < 3; index++)
                      Icon(
                        Icons.star,
                        size: 13 * scale,
                        color: scheme.onPrimary,
                      ),
                  ],
                ),
              ),
            ),
          ),
      ],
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
                    size: Size.fromHeight(12 * scale),
                    painter: _RulePainter(
                      share: (seconds / total).clamp(0.0, 1.0),
                      ink: urgent ? scheme.error : _ink,
                      faint: scheme.outlineVariant,
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
        SizedBox(width: QuizmoSpace.md * scale),
        MemeClockTime(
          seconds: seconds,
          urgent: urgent,
          scale: scale * 1.1,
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
  }) => Wrap(
    alignment: WrapAlignment.center,
    spacing: 7 * scale,
    runSpacing: 7 * scale,
    children: [
      for (var index = 0; index < total; index++)
        AnimatedContainer(
          duration: QuizmoMotion.of(context, QuizmoMotion.fast),
          width: 18 * scale,
          height: 24 * scale,
          decoration: BoxDecoration(
            color: index < done ? _ink : Colors.transparent,
            border: Border.all(color: _ink, width: 1.5 * scale),
          ),
        ),
    ],
  );

  @override
  Duration get enterDuration => const Duration(milliseconds: 700);

  @override
  Widget enter(BuildContext context, double t, Widget child) {
    // The spinning headline.
    final eased = Curves.easeOutCubic.transform(t);
    return Opacity(
      opacity: memePart(t, 0, 0.25),
      child: Transform.rotate(
        angle: (1 - eased) * math.pi * 3,
        child: Transform.scale(scale: 0.15 + 0.85 * eased, child: child),
      ),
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
    final centre = size.center(Offset.zero);
    final win = kind == MemeFxKind.winner;
    if (win) {
      // The rays of the extra edition.
      final grow = memePart(t, 0, 0.5, Curves.easeOutCubic);
      final fade = 1 - memePart(t, 0.55, 1);
      const rays = 18;
      final reach = size.longestSide * 0.75 * grow;
      for (var index = 0; index < rays; index++) {
        final angle = index * math.pi * 2 / rays + seed;
        const half = math.pi / rays / 2.4;
        canvas.drawPath(
          Path()
            ..moveTo(centre.dx, centre.dy)
            ..lineTo(
              centre.dx + math.cos(angle - half) * reach,
              centre.dy + math.sin(angle - half) * reach,
            )
            ..lineTo(
              centre.dx + math.cos(angle + half) * reach,
              centre.dy + math.sin(angle + half) * reach,
            )
            ..close(),
          Paint()
            ..color = (index.isEven ? _ink : _red).withValues(
              alpha: 0.16 * fade,
            ),
        );
      }
    }
    // Ink stars stamped around the picture.
    final count = win ? 14 : 5;
    for (var index = 0; index < count; index++) {
      final start = memeNoise(seed + index, 2) * (win ? 0.4 : 0.2);
      final land = memePart(t, start, start + 0.18, Curves.easeOutBack);
      if (land <= 0) continue;
      final at = Offset(
        (0.08 + memeNoise(seed + index, 3) * 0.84) * size.width,
        (0.08 + memeNoise(seed + index, 4) * 0.84) * size.height,
      );
      final radius =
          (size.shortestSide * 0.06).clamp(10.0, 44.0) *
          (0.6 + memeNoise(seed + index, 5) * 0.6);
      canvas.drawPath(
        memeStar(at, radius * (1.6 - 0.6 * land), index * 0.7),
        Paint()
          ..color = (index % 3 == 0 ? _red : _ink).withValues(
            alpha: 0.85 * (1 - memePart(t, 0.75, 1)),
          ),
      );
    }
  }
}

/// The page: faint rules between the columns.
class _ColumnPainter extends CustomPainter {
  const _ColumnPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = _ink.withValues(alpha: 0.05)
      ..strokeWidth = 1;
    const columns = 180.0;
    for (var x = columns; x < size.width; x += columns) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
  }

  @override
  bool shouldRepaint(_ColumnPainter oldDelegate) => false;
}

/// Two lines of print under a picture; [seed] varies their length.
class _CaptionPainter extends CustomPainter {
  const _CaptionPainter(this.seed);
  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = _ink.withValues(alpha: 0.35);
    final line = size.height * 0.28;
    canvas
      ..drawRect(Rect.fromLTWH(0, 0, size.width, line), paint)
      ..drawRect(
        Rect.fromLTWH(
          0,
          size.height - line,
          size.width * (0.45 + memeNoise(seed, 9) * 0.4),
          line,
        ),
        paint,
      );
  }

  @override
  bool shouldRepaint(_CaptionPainter oldDelegate) => seed != oldDelegate.seed;
}

/// A hairline over a thick rule; the thick one is as long as [share].
class _RulePainter extends CustomPainter {
  const _RulePainter({
    required this.share,
    required this.ink,
    required this.faint,
  });

  final double share;
  final Color ink;
  final Color faint;

  @override
  void paint(Canvas canvas, Size size) {
    final hair = size.height * 0.12;
    canvas
      ..drawRect(Rect.fromLTWH(0, 0, size.width, hair), Paint()..color = ink)
      ..drawRect(
        Rect.fromLTWH(0, size.height * 0.4, size.width, size.height * 0.6),
        Paint()..color = faint,
      )
      ..drawRect(
        Rect.fromLTWH(
          0,
          size.height * 0.4,
          size.width * share,
          size.height * 0.6,
        ),
        Paint()..color = ink,
      );
  }

  @override
  bool shouldRepaint(_RulePainter oldDelegate) =>
      share != oldDelegate.share ||
      ink != oldDelegate.ink ||
      faint != oldDelegate.faint;
}
