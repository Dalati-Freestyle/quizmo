import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/net/retry_backoff.dart';

void main() {
  test('the pause doubles with every failed attempt up to the maximum', () {
    final backoff = RetryBackoff(
      base: const Duration(seconds: 1),
      max: const Duration(seconds: 10),
    );
    expect(backoff.ceilingFor(1), const Duration(seconds: 1));
    expect(backoff.ceilingFor(2), const Duration(seconds: 2));
    expect(backoff.ceilingFor(3), const Duration(seconds: 4));
    expect(backoff.ceilingFor(4), const Duration(seconds: 8));
    expect(backoff.ceilingFor(5), const Duration(seconds: 10));
    expect(backoff.ceilingFor(1000), const Duration(seconds: 10));
    expect(backoff.ceilingFor(0), const Duration(seconds: 1));
  });

  test('every pause lies between half of the ceiling and the ceiling', () {
    final backoff = RetryBackoff(
      base: const Duration(seconds: 2),
      max: const Duration(seconds: 15),
      random: Random(1),
    );
    for (var attempt = 1; attempt <= 6; attempt++) {
      final ceiling = backoff.ceilingFor(attempt);
      for (var i = 0; i < 200; i++) {
        final delay = backoff.delayFor(attempt);
        expect(delay, greaterThanOrEqualTo(ceiling ~/ 2));
        expect(delay, lessThanOrEqualTo(ceiling));
      }
    }
  });

  test('devices that fail together do not come back together', () {
    final backoff = RetryBackoff(random: Random(42));
    final delays = {for (var i = 0; i < 100; i++) backoff.delayFor(1)};
    // Spread over the window instead of one shared instant.
    expect(delays.length, greaterThan(90));
  });
}
