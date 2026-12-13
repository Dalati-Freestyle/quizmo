import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/vibration_strength.dart';

/// Total time a pattern keeps the motor running.
int _on(List<int> pattern) =>
    [for (var index = 0; index < pattern.length; index += 2) pattern[index]]
        .fold(0, (sum, part) => sum + part);

void main() {
  const chosen = [
    VibrationStrength.light,
    VibrationStrength.normal,
    VibrationStrength.strong,
  ];

  test('"Aus" silences every cue', () {
    for (final cue in VibrationCue.values) {
      final vibration = VibrationStrength.off.cue(cue);
      expect(vibration.pattern, isEmpty, reason: cue.name);
      expect(vibration.amplitude, 0, reason: cue.name);
    }
  });

  test('every cue has a valid pattern in every strength', () {
    for (final strength in chosen) {
      for (final cue in VibrationCue.values) {
        final vibration = strength.cue(cue);
        // Starts and ends with "on": an odd number of positive durations.
        expect(vibration.pattern.length.isOdd, isTrue, reason: '$vibration');
        expect(vibration.pattern.every((part) => part > 0), isTrue);
        expect(vibration.amplitude, strength.amplitude);
        expect(vibration.name, '${strength.name}/${cue.name}');
      }
    }
  });

  test('a stronger setting makes every cue longer', () {
    for (final cue in VibrationCue.values) {
      final lengths = [for (final s in chosen) _on(s.cue(cue).pattern)];
      expect(lengths[0], lessThan(lengths[1]), reason: cue.name);
      expect(lengths[1], lessThan(lengths[2]), reason: cue.name);
    }
  });

  test('the cues can be told apart by their rhythm', () {
    for (final strength in chosen) {
      final locked = strength.cue(VibrationCue.answerLocked).pattern;
      final right = strength.cue(VibrationCue.right).pattern;
      final wrong = strength.cue(VibrationCue.wrong).pattern;
      // One tick, two rising pulses, one long buzz.
      expect(locked, hasLength(1));
      expect(right, hasLength(3));
      expect(right.last, greaterThan(right.first));
      expect(wrong, hasLength(1));
      expect(wrong.single, greaterThanOrEqualTo(3 * locked.single));
      expect(wrong.single, greaterThan(right.last));
    }
  });

  test('cues stay short next to "Du bist dran"', () {
    for (final strength in chosen) {
      for (final cue in VibrationCue.values) {
        final total = strength.cue(cue).pattern.fold(0, (a, b) => a + b);
        expect(total, lessThanOrEqualTo(500), reason: '$strength $cue');
      }
    }
  });

  test('the selectable strengths are unchanged', () {
    expect(VibrationStrength.values.map((value) => value.name), [
      'off',
      'light',
      'normal',
      'strong',
    ]);
    expect(VibrationStrength.normal.pattern, [200, 100, 200]);
    expect(VibrationStrength.fromName('strong'), VibrationStrength.strong);
    expect(
      VibrationStrength.fromName('normal/right'),
      VibrationStrength.normal,
    );
    expect(VibrationStrength.fromName(null), VibrationStrength.fallback);
  });
}
