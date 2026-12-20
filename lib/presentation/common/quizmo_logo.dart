import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import 'quizmo_theme.dart';

/// The Quizmo sign: a gold "Q" on a dark roundel inside a ring of marquee
/// bulbs.
///
/// Painted, so it is sharp at every size and needs no asset. The app icons
/// of the platforms still come from `assets/branding/logo.png`
/// (`tool/generate_app_icons.ps1`).
class QuizmoLogo extends StatelessWidget {
  const QuizmoLogo({this.size = 40, super.key});

  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: context.tr("Quizmo logo"),
    child: ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: CustomPaint(painter: _LogoPainter(size: size)),
      ),
    ),
  );
}

class _LogoPainter extends CustomPainter {
  const _LogoPainter({required this.size});

  final double size;

  // The sign keeps its colours in both themes, like a logo should.
  static const Color _gold = kQuizmoSeed;
  static const Color _ring = Color(0xFF1F1B14);
  static const Color _red = Color(0xFFC8281E);

  @override
  void paint(Canvas canvas, Size box) {
    final centre = box.center(Offset.zero);
    final radius = box.shortestSide / 2;

    // Red rim, dark ring for the bulbs, gold face.
    canvas
      ..drawCircle(centre, radius, Paint()..color = _red)
      ..drawCircle(centre, radius * 0.92, Paint()..color = _ring)
      ..drawCircle(centre, radius * 0.66, Paint()..color = _gold);

    // Bulbs: fewer on a small logo, so they stay dots and not noise.
    final bulbs = size < 48 ? 10 : 16;
    final bulb = radius * (size < 48 ? 0.075 : 0.06);
    final lit = Paint()..color = _gold;
    for (var index = 0; index < bulbs; index++) {
      final angle = 2 * math.pi * index / bulbs - math.pi / 2;
      canvas.drawCircle(
        centre + Offset(math.cos(angle), math.sin(angle)) * radius * 0.79,
        bulb,
        lit,
      );
    }

    final letter = TextPainter(
      text: TextSpan(
        text: 'Q',
        style: TextStyle(
          fontFamily: QuizmoFonts.poster,
          fontSize: radius * 0.98,
          height: 1,
          color: _ring,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    letter.paint(
      canvas,
      centre - Offset(letter.width / 2, letter.height / 2 + radius * 0.02),
    );
    letter.dispose();
  }

  @override
  bool shouldRepaint(_LogoPainter oldDelegate) => size != oldDelegate.size;
}
