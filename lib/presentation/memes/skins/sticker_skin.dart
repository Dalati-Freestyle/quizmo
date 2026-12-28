/// The sticker wall: every meme is a print taped to a wall, a little
/// crooked. Votes land as stickers around it, the winner gets a stamp and a
/// shower of paper, the clock is a strip of tape that is torn off.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/models/models.dart';
import '../../common/quizmo_theme.dart';
import '../meme_skin.dart';

const Color _paper = Color(0xFFFDFCF8);
const Color _tape = Color(0xFFE9D9A6);
const List<Color> _stickers = [
  Color(0xFFFF5A5F),
  Color(0xFFFFC53D),
  Color(0xFF2EC4B6),
  Color(0xFF5B8DEF),
  Color(0xFFB57BEE),
];

/// The sticker wall style.
final class StickerSkin extends MemeSkin {
  const StickerSkin();

  @override
  LookStyle get style => LookStyle.stickers;
  @override
  String get label => 'Sticker-Wand';
  @override
  IconData get icon => Icons.sticky_note_2_outlined;
  @override
  bool get plainType => false;

  @override
  ColorScheme scheme(Brightness brightness) => brightness == Brightness.dark
      ? memeScheme(
          brightness: brightness,
          surface: const Color(0xFF1C1D21),
          ladder: const [
            Color(0xFF131417),
            Color(0xFF24262B),
            Color(0xFF2A2C32),
            Color(0xFF32353C),
            Color(0xFF3C4048),
          ],
          ink: const Color(0xFFF5F2EA),
          quiet: const Color(0xFFB5B2AA),
          line: const Color(0xFF85837D),
          faintLine: const Color(0xFF3F4249),
          primary: const Color(0xFF7FB0FF),
          onPrimary: const Color(0xFF061A3D),
          primaryContainer: const Color(0xFF1E3358),
          onPrimaryContainer: const Color(0xFFD6E4FF),
          tertiary: const Color(0xFFFF6B6B),
          onTertiary: const Color(0xFF3B0606),
          tertiaryContainer: const Color(0xFF5C1B1B),
          onTertiaryContainer: const Color(0xFFFFDAD6),
        )
      : memeScheme(
          brightness: brightness,
          surface: const Color(0xFFEFEBE2),
          ladder: const [
            Color(0xFFFFFFFF),
            Color(0xFFFBF9F4),
            Color(0xFFF3EFE7),
            Color(0xFFEAE5DB),
            Color(0xFFDFD9CD),
          ],
          ink: const Color(0xFF1D1C1A),
          quiet: const Color(0xFF5A5750),
          line: const Color(0xFF7F7B72),
          faintLine: const Color(0xFFD3CCBE),
          primary: const Color(0xFF2456D6),
          onPrimary: const Color(0xFFFFFFFF),
          primaryContainer: const Color(0xFFDCE6FF),
          onPrimaryContainer: const Color(0xFF0A1F5C),
          tertiary: const Color(0xFFD23B3B),
          onTertiary: const Color(0xFFFFFFFF),
          tertiaryContainer: const Color(0xFFFFDAD6),
          onTertiaryContainer: const Color(0xFF410002),
        );

  @override
  Widget backdrop(BuildContext context, Widget child) => RepaintBoundary(
    child: CustomPaint(
      painter: _WallPainter(Theme.of(context).colorScheme.outlineVariant),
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
    // A print never hangs straight: up to two degrees either way.
    final tilt = (memeNoise(seed, 1) - 0.5) * 0.07;
    Widget tape(double turn) => Transform.rotate(
      angle: turn,
      child: Container(
        width: 46 * scale,
        height: 14 * scale,
        color: _tape.withValues(alpha: 0.85),
      ),
    );
    return Transform.rotate(
      angle: tilt,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: _paper,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.28),
                  blurRadius: 10 * scale,
                  offset: Offset(0, 4 * scale),
                ),
              ],
            ),
            child: Padding(padding: EdgeInsets.all(6 * scale), child: child),
          ),
          PositionedDirectional(
            top: -6 * scale,
            start: 14 * scale,
            child: ExcludeSemantics(child: tape(-0.12)),
          ),
          PositionedDirectional(
            top: -6 * scale,
            end: 14 * scale,
            child: ExcludeSemantics(child: tape(0.1)),
          ),
          if (highlight)
            PositionedDirectional(
              bottom: -18 * scale,
              end: -14 * scale,
              child: ExcludeSemantics(
                child: Transform.rotate(
                  angle: -0.24,
                  child: CustomPaint(
                    size: Size.square(58 * scale),
                    painter: _StampPainter(scheme.tertiary),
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
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(
          child: total > 0
              ? ExcludeSemantics(
                  child: CustomPaint(
                    size: Size.fromHeight(14 * scale),
                    painter: _TapePainter(
                      left: (seconds / total).clamp(0.0, 1.0),
                      tape: urgent ? scheme.error : _tape,
                      track: scheme.outlineVariant,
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
      spacing: 10 * scale,
      runSpacing: 10 * scale,
      children: [
        for (var index = 0; index < total; index++)
          Transform.rotate(
            angle: (memeNoise(index, 7) - 0.5) * 0.3,
            child: AnimatedContainer(
              duration: QuizmoMotion.of(context, QuizmoMotion.base),
              curve: Curves.easeOutBack,
              width: 26 * scale,
              height: 30 * scale,
              decoration: BoxDecoration(
                color: index < done
                    ? _stickers[index % _stickers.length]
                    : Colors.transparent,
                border: Border.all(
                  color: index < done ? _paper : scheme.outline,
                  width: (index < done ? 3 : 1.5) * scale,
                ),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Duration get enterDuration => const Duration(milliseconds: 520);

  @override
  Widget enter(BuildContext context, double t, Widget child) {
    // Slapped onto the wall: comes in big and crooked, overshoots, sits.
    final settle = Curves.easeOutBack.transform(t);
    return Opacity(
      opacity: memePart(t, 0, 0.25),
      child: Transform.rotate(
        angle: (1 - Curves.easeOutCubic.transform(t)) * -0.14,
        child: Transform.scale(scale: 1.4 - 0.4 * settle, child: child),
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
    final fade = 1 - memePart(t, 0.8, 1, Curves.easeIn);
    if (kind == MemeFxKind.winner) {
      // Paper snippets fall past the print.
      for (var index = 0; index < 34; index++) {
        final start = memeNoise(seed + index, 2) * 0.35;
        final fall = memePart(t, start, start + 0.6, Curves.easeIn);
        if (fall <= 0) continue;
        final x =
            memeNoise(seed + index, 3) * size.width +
            math.sin(fall * 6 + index) * 14;
        final y = -20 + fall * (size.height + 40);
        canvas
          ..save()
          ..translate(x, y)
          ..rotate(fall * 9 + index)
          ..drawRect(
            Rect.fromCenter(center: Offset.zero, width: 12, height: 7),
            Paint()
              ..color = _stickers[index % _stickers.length].withValues(
                alpha: fade,
              ),
          )
          ..restore();
      }
    }
    // Stickers fly in from the edge and stick around the print.
    final count = kind == MemeFxKind.winner ? 9 : 6;
    final centre = size.center(Offset.zero);
    for (var index = 0; index < count; index++) {
      final start = index * 0.07;
      final land = memePart(t, start, start + 0.3, Curves.easeOutCubic);
      if (land <= 0) continue;
      final angle = memeNoise(seed + index, 4) * math.pi * 2;
      final rest =
          centre +
          Offset(
            math.cos(angle) * size.width * 0.42,
            math.sin(angle) * size.height * 0.42,
          );
      final from =
          centre +
          Offset(math.cos(angle) * size.width, math.sin(angle) * size.height);
      final at = Offset.lerp(from, rest, land)!;
      // A little squash when it hits the wall.
      final pop =
          1 + 0.35 * math.sin(memePart(t, start + 0.3, start + 0.45) * math.pi);
      final radius = (size.shortestSide * 0.055).clamp(10.0, 34.0) * pop;
      final color = _stickers[(seed + index) % _stickers.length].withValues(
        alpha: fade,
      );
      final edge = Paint()
        ..color = _paper.withValues(alpha: fade)
        ..style = PaintingStyle.stroke
        ..strokeWidth = radius * 0.28
        ..strokeJoin = StrokeJoin.round;
      final shape = switch (index % 3) {
        0 => memeStar(at, radius, angle),
        1 => memeHeart(at, radius * 0.8),
        _ => Path()..addOval(Rect.fromCircle(center: at, radius: radius * 0.8)),
      };
      canvas
        ..drawPath(shape, edge)
        ..drawPath(shape, Paint()..color = color);
    }
  }
}

/// The wall: a faint grid of dots, like a pinboard.
class _WallPainter extends CustomPainter {
  const _WallPainter(this.dot);
  final Color dot;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = dot.withValues(alpha: 0.5);
    const step = 28.0;
    for (var y = step / 2; y < size.height; y += step) {
      for (var x = step / 2; x < size.width; x += step) {
        canvas.drawCircle(Offset(x, y), 1.2, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_WallPainter oldDelegate) => dot != oldDelegate.dot;
}

/// The clock: tape on a pencil line, torn off from the end.
class _TapePainter extends CustomPainter {
  const _TapePainter({
    required this.left,
    required this.tape,
    required this.track,
  });

  final double left;
  final Color tape;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final middle = size.height / 2;
    canvas.drawLine(
      Offset(0, middle),
      Offset(size.width, middle),
      Paint()
        ..color = track
        ..strokeWidth = 1.5,
    );
    if (left <= 0) return;
    final end = size.width * left;
    // The torn end: a few teeth.
    final teeth = size.height / 4;
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(end, 0);
    for (var y = 0.0; y < size.height; y += teeth) {
      path
        ..lineTo(end - teeth * 0.8, y + teeth / 2)
        ..lineTo(end, math.min(size.height, y + teeth));
    }
    path
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = tape.withValues(alpha: 0.92));
  }

  @override
  bool shouldRepaint(_TapePainter oldDelegate) =>
      left != oldDelegate.left ||
      tape != oldDelegate.tape ||
      track != oldDelegate.track;
}

/// The winner's stamp: two rings and a star, not quite evenly inked.
class _StampPainter extends CustomPainter {
  const _StampPainter(this.ink);
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    final stroke = Paint()
      ..color = ink.withValues(alpha: 0.9)
      ..style = PaintingStyle.stroke
      ..strokeWidth = radius * 0.12;
    canvas
      ..drawCircle(centre, radius * 0.92, stroke)
      ..drawCircle(centre, radius * 0.72, stroke..strokeWidth = radius * 0.05)
      ..drawPath(
        memeStar(centre, radius * 0.5),
        Paint()..color = ink.withValues(alpha: 0.9),
      );
  }

  @override
  bool shouldRepaint(_StampPainter oldDelegate) => ink != oldDelegate.ink;
}
