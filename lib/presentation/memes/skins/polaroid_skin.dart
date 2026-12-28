/// Instant photos on a dark table: a meme drops in white and develops, the
/// clock is a strip of film, votes glint like a lens and the winner gets
/// the flash.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/models/models.dart';
import '../../common/quizmo_theme.dart';
import '../meme_skin.dart';

const Color _paper = Color(0xFFF7F4EC);
const ColorFilter _developed = ColorFilter.mode(
  Color(0x00000000),
  BlendMode.dst,
);

/// A four-pointed glint around [centre].
Path _glint(Offset centre, double radius) {
  final path = Path();
  for (var index = 0; index < 8; index++) {
    final r = index.isEven ? radius : radius * 0.18;
    final angle = index * math.pi / 4;
    final point = centre + Offset(math.cos(angle), math.sin(angle)) * r;
    index == 0
        ? path.moveTo(point.dx, point.dy)
        : path.lineTo(point.dx, point.dy);
  }
  return path..close();
}

/// The instant photo style.
final class PolaroidSkin extends MemeSkin {
  const PolaroidSkin();

  @override
  LookStyle get style => LookStyle.polaroid;
  @override
  String get label => 'Sofortbild';
  @override
  IconData get icon => Icons.photo_camera_outlined;

  @override
  ColorScheme scheme(Brightness brightness) => brightness == Brightness.dark
      ? memeScheme(
          brightness: brightness,
          surface: const Color(0xFF211C18),
          ladder: const [
            Color(0xFF16120F),
            Color(0xFF2A2420),
            Color(0xFF302923),
            Color(0xFF3A322B),
            Color(0xFF463D35),
          ],
          ink: const Color(0xFFF5EFE6),
          quiet: const Color(0xFFB9AFA2),
          line: const Color(0xFF8A7F72),
          faintLine: const Color(0xFF4A4038),
          primary: const Color(0xFFFFB454),
          onPrimary: const Color(0xFF2A1800),
          primaryContainer: const Color(0xFF5A3A0A),
          onPrimaryContainer: const Color(0xFFFFE2B8),
          tertiary: const Color(0xFF7FD1C8),
          onTertiary: const Color(0xFF00201D),
          tertiaryContainer: const Color(0xFF0E4640),
          onTertiaryContainer: const Color(0xFFC6F4EE),
        )
      : memeScheme(
          brightness: brightness,
          surface: const Color(0xFFE9E1D5),
          ladder: const [
            Color(0xFFFFFFFF),
            Color(0xFFF6F1E9),
            Color(0xFFEFE8DD),
            Color(0xFFE5DCCE),
            Color(0xFFD8CDBC),
          ],
          ink: const Color(0xFF221C16),
          quiet: const Color(0xFF5C5247),
          line: const Color(0xFF85796B),
          faintLine: const Color(0xFFC4B8A6),
          primary: const Color(0xFF8F4A0C),
          onPrimary: const Color(0xFFFFFFFF),
          primaryContainer: const Color(0xFFFFDDB8),
          onPrimaryContainer: const Color(0xFF3A1E00),
          tertiary: const Color(0xFF1F7A72),
          onTertiary: const Color(0xFFFFFFFF),
          tertiaryContainer: const Color(0xFFC6F4EE),
          onTertiaryContainer: const Color(0xFF00201D),
        );

  @override
  Widget backdrop(BuildContext context, Widget child) => RepaintBoundary(
    child: CustomPaint(
      painter: _GrainPainter(Theme.of(context).colorScheme.onSurface),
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
    final tilt = (memeNoise(seed, 1) - 0.5) * 0.09;
    return Transform.rotate(
      angle: tilt,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.topCenter,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: _paper,
              borderRadius: BorderRadius.circular(2 * scale),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.38),
                  blurRadius: 16 * scale,
                  offset: Offset(0, 7 * scale),
                ),
                if (highlight)
                  BoxShadow(
                    color: scheme.primary.withValues(alpha: 0.6),
                    blurRadius: 22 * scale,
                  ),
              ],
            ),
            // The wide lower edge of an instant photo.
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                8 * scale,
                8 * scale,
                8 * scale,
                26 * scale,
              ),
              child: child,
            ),
          ),
          if (highlight)
            // Pinned up: the one that made it to the wall.
            Positioned(
              top: -9 * scale,
              child: ExcludeSemantics(
                child: CustomPaint(
                  size: Size.square(20 * scale),
                  painter: const _PinPainter(),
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
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(
          child: total > 0
              ? ExcludeSemantics(
                  child: CustomPaint(
                    size: Size.fromHeight(16 * scale),
                    painter: _FilmPainter(
                      share: (seconds / total).clamp(0.0, 1.0),
                      strip: const Color(0xFF16120F),
                      light: urgent ? scheme.error : scheme.primary,
                      dark: scheme.surfaceContainerHighest,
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
    final scheme = Theme.of(context).colorScheme;
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 9 * scale,
      runSpacing: 9 * scale,
      children: [
        for (var index = 0; index < total; index++)
          Transform.rotate(
            angle: (memeNoise(index, 7) - 0.5) * 0.3,
            child: Container(
              width: 22 * scale,
              height: 26 * scale,
              padding: EdgeInsets.fromLTRB(
                2.5 * scale,
                2.5 * scale,
                2.5 * scale,
                7 * scale,
              ),
              color: _paper,
              child: AnimatedContainer(
                duration: QuizmoMotion.of(context, QuizmoMotion.slow),
                color: index < done ? scheme.primary : const Color(0xFF3A322B),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Duration get enterDuration => const Duration(milliseconds: 950);

  @override
  Widget enter(BuildContext context, double t, Widget child) {
    // Drops out of the camera all white, then the picture develops.
    final drop = memePart(t, 0, 0.3, Curves.easeOutCubic);
    final white = 1 - memePart(t, 0.2, 1, Curves.easeInOut);
    return Opacity(
      opacity: memePart(t, 0, 0.12),
      child: Transform.translate(
        offset: Offset(0, -34 * (1 - drop)),
        child: ColorFiltered(
          colorFilter: white <= 0
              ? _developed
              : ColorFilter.mode(
                  _paper.withValues(alpha: white),
                  BlendMode.srcATop,
                ),
          child: child,
        ),
      ),
    );
  }

  @override
  Duration fxDuration(MemeFxKind kind) => kind == MemeFxKind.winner
      ? const Duration(milliseconds: 1900)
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
    final win = kind == MemeFxKind.winner;
    // The flash: full for the winner, a blink for a vote.
    final flash = 1 - memePart(t, 0, win ? 0.28 : 0.14, Curves.easeOut);
    if (flash > 0) {
      canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..color = Colors.white.withValues(alpha: (win ? 0.85 : 0.3) * flash),
      );
    }
    // Glints that twinkle once.
    final count = win ? 16 : 5;
    for (var index = 0; index < count; index++) {
      final start = 0.08 + memeNoise(seed + index, 2) * (win ? 0.5 : 0.3);
      final life = memePart(t, start, start + 0.35);
      if (life <= 0 || life >= 1) continue;
      final shine = math.sin(life * math.pi);
      final at = Offset(
        (0.05 + memeNoise(seed + index, 3) * 0.9) * size.width,
        (0.05 + memeNoise(seed + index, 4) * 0.9) * size.height,
      );
      final radius =
          (size.shortestSide * 0.08).clamp(12.0, 56.0) *
          (0.5 + memeNoise(seed + index, 5) * 0.8) *
          shine;
      canvas.drawPath(
        _glint(at, radius),
        Paint()
          ..color = (index.isEven ? Colors.white : scheme.primary).withValues(
            alpha: 0.95 * shine,
          ),
      );
    }
  }
}

/// The table: a faint grain of long lines.
class _GrainPainter extends CustomPainter {
  const _GrainPainter(this.ink);
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = ink.withValues(alpha: 0.028)
      ..strokeWidth = 1;
    var row = 0;
    for (var y = 6.0; y < size.height; y += 9 + memeNoise(row, 3) * 14) {
      final from = memeNoise(row, 1) * size.width * 0.4;
      final to = size.width * (0.6 + memeNoise(row, 2) * 0.4);
      canvas.drawLine(Offset(from, y), Offset(to, y), paint);
      row++;
    }
  }

  @override
  bool shouldRepaint(_GrainPainter oldDelegate) => ink != oldDelegate.ink;
}

/// A red pin with a highlight.
class _PinPainter extends CustomPainter {
  const _PinPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    final radius = size.width / 2;
    canvas
      ..drawCircle(
        centre + Offset(radius * 0.18, radius * 0.3),
        radius,
        Paint()..color = Colors.black.withValues(alpha: 0.3),
      )
      ..drawCircle(centre, radius, Paint()..color = const Color(0xFFD9342B))
      ..drawCircle(
        centre - Offset(radius * 0.3, radius * 0.3),
        radius * 0.3,
        Paint()..color = Colors.white.withValues(alpha: 0.7),
      );
  }

  @override
  bool shouldRepaint(_PinPainter oldDelegate) => false;
}

/// A strip of film with sprocket holes; the frames up to [share] are lit.
class _FilmPainter extends CustomPainter {
  const _FilmPainter({
    required this.share,
    required this.strip,
    required this.light,
    required this.dark,
  });

  final double share;
  final Color strip;
  final Color light;
  final Color dark;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(2)),
      Paint()..color = strip,
    );
    final frames = (size.width / (size.height * 1.3)).floor().clamp(4, 40);
    final width = size.width / frames;
    final lit = (share * frames).ceil();
    final inset = size.height * 0.22;
    for (var index = 0; index < frames; index++) {
      canvas.drawRect(
        Rect.fromLTWH(
          index * width + width * 0.12,
          inset,
          width * 0.76,
          size.height - inset * 2,
        ),
        Paint()..color = index < lit ? light : dark,
      );
    }
  }

  @override
  bool shouldRepaint(_FilmPainter oldDelegate) =>
      share != oldDelegate.share ||
      strip != oldDelegate.strip ||
      light != oldDelegate.light ||
      dark != oldDelegate.dark;
}
