import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/common/device_vibration.dart';
import 'package:quizmo/presentation/settings/vibration_settings.dart';

void main() {
  test('the strengths differ clearly and "Aus" never vibrates', () {
    expect(VibrationStrength.off.pattern, isEmpty);
    int total(VibrationStrength s) =>
        [for (var i = 0; i < s.pattern.length; i += 2) s.pattern[i]]
            .fold(0, (a, b) => a + b);
    expect(
      total(VibrationStrength.light),
      lessThan(total(VibrationStrength.normal)),
    );
    expect(
      total(VibrationStrength.normal),
      lessThan(total(VibrationStrength.strong)),
    );
    expect(
      VibrationStrength.light.amplitude,
      lessThan(VibrationStrength.strong.amplitude),
    );
    // Strong enough to feel, unlike the 50 ms tick of HapticFeedback.
    expect(total(VibrationStrength.normal), greaterThanOrEqualTo(300));
    expect(VibrationStrength.fromName(null), VibrationStrength.normal);
    expect(VibrationStrength.fromName('strong'), VibrationStrength.strong);
  });

  test('failures are reported instead of failing silently', () {
    expect(vibrationProblem(VibrationResult.done), isNull);
    expect(vibrationProblem(VibrationResult.blocked), contains('blockiert'));
    expect(
      vibrationProblem(VibrationResult.unavailable),
      'Vibration auf diesem Gerät nicht verfügbar.',
    );
  });

  testWidgets('on iOS the setting is visible but disabled', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: VibrationStrengthTile(
            support: VibrationSupport.unavailableOnIos,
          ),
        ),
      ),
    );
    expect(find.text('Vibrationsstärke'), findsOneWidget);
    expect(find.text('Auf iOS nicht verfügbar'), findsOneWidget);
    final test = tester.widget<ButtonStyleButton>(
      find.byKey(const ValueKey('vibration-test')),
    );
    expect(test.onPressed, isNull);
  });

  testWidgets('the setting offers Aus, Leicht, Normal and Stark', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: VibrationStrengthTile(support: VibrationSupport.available),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('vibration-strength')));
    await tester.pumpAndSettle();
    for (final label in ['Aus', 'Leicht', 'Normal', 'Stark']) {
      expect(find.text(label), findsWidgets);
    }
  });
}
