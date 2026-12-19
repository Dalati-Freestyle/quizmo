/// The colour vision palettes (#163) under a simulation of each type.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/models.dart';

void main() {
  final modes = ColorVision.values.where((v) => v != ColorVision.off);

  test('the simulation knows the classic mix-ups', () {
    // Red and green of the same brightness.
    final (red, green) = (0xB05040, 0x7C7330);
    expect(ColorVision.off.distance(red, green), greaterThan(40));
    expect(ColorVision.deuteranopia.distance(red, green), lessThan(20));
    expect(ColorVision.off.distance(0x123456, 0x123456), 0);
  });

  for (final vision in modes) {
    test('${vision.name}: every team colour is told apart', () {
      final colors = [for (final c in TeamColor.values) vision.paint(c)];
      for (final (i, a) in colors.indexed) {
        for (final (j, b) in colors.take(i).indexed) {
          expect(
            vision.distance(a, b),
            greaterThan(i < 8 && j < 8 ? 20 : 12),
            reason: '${TeamColor.values[i].name} / ${TeamColor.values[j].name}',
          );
        }
        // As visible on dark and light grounds as the normal palette.
        expect(contrastRatio(a & 0xFFFFFF, 0x140F0D), greaterThan(3));
        expect(contrastRatio(a & 0xFFFFFF, 0xFAF6EE), greaterThan(2.9));
      }
    });

    test('${vision.name}: right, attention and wrong are told apart', () {
      for (final dark in [true, false]) {
        final s = vision.status(dark: dark)!;
        for (final (name, a, b) in [
          ('right/wrong', s.success, s.error),
          ('right/attention', s.success, s.warning),
          ('attention/wrong', s.warning, s.error),
        ]) {
          expect(
            vision.distance(a, b),
            greaterThan(12),
            reason: '$name ${dark ? 'dark' : 'light'}',
          );
        }
      }
    });
  }

  test('stored colours stay, only the painted one changes', () {
    final green = TeamColor.green.argb;
    expect(ColorVision.off.paintValue(green), green);
    expect(ColorVision.off.paintValue(0xFF123456), 0xFF123456);
    expect(
      ColorVision.protanopia.paintValue(green),
      ColorVision.protanopia.paint(TeamColor.green),
    );
    expect(ColorVision.byName('nonsense'), ColorVision.off);
  });

  test('the design warns about an accent that looks like a team', () {
    final accent = ColorVision.deuteranopia.paint(TeamColor.blue) & 0xFFFFFF;
    final warnings = QuizDesign(accentColor: accent).warnings
        .whereType<AccentLikeTeamColor>();
    expect(
      warnings.map((w) => (w.vision, w.color)),
      contains((ColorVision.deuteranopia, TeamColor.blue)),
    );
    expect(
      const QuizDesign(accentColor: 0xFFD23F).warnings
          .whereType<AccentLikeTeamColor>(),
      isEmpty,
    );
  });
}
