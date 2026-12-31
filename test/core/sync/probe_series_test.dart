/// The clock stays exact for a whole game, also on phones that save power
/// (#232). Simulated answers, the real estimator.
library;

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/sync/clock_sync.dart';

/// 95 % of the errors over [minutes] of a game, in microseconds.
int errorAfter({
  required int minutes,
  required int probes,
  required double slowShare,
  required int seed,
}) {
  final random = Random(seed);
  const offset = 5000000;
  // The clock of the device gains 20 millionths.
  int device(int host) => host + offset + host ~/ 50000;
  final estimator = ClockSyncEstimator();
  final errors = <int>[];
  for (var at = 0; at < minutes * 60000000; at += 10000000) {
    var now = at;
    for (var i = 0; i < probes; i++) {
      final there = 1000 + random.nextInt(2000);
      // Only the first answer finds the radio asleep.
      final asleep = i == 0 && random.nextDouble() < slowShare;
      final back =
          1000 + random.nextInt(2000) + (asleep ? random.nextInt(100000) : 0);
      estimator.add(
        ClockSample(
          clientSentAtMicros: device(now),
          hostTimeMicros: now + there,
          clientReceivedAtMicros: device(now + there + back),
        ),
      );
      now += there + back + 40000;
    }
    // Any moment until the next series.
    final press = now + random.nextInt(9000000);
    if (at >= 60000000) {
      errors.add((estimator.toHostTimestamp(device(press)) - press).abs());
    }
  }
  errors.sort();
  return errors[errors.length * 95 ~/ 100];
}

void main() {
  test('delayed answers do not bend the clock within twenty minutes', () {
    for (final share in [0.0, 0.9, 1.0]) {
      expect(
        errorAfter(minutes: 20, probes: 5, slowShare: share, seed: 7),
        lessThan(1500),
        reason: '$share of the first answers were late',
      );
    }
  });

  test('single probes would: the reason for the series', () {
    expect(
      errorAfter(minutes: 20, probes: 1, slowShare: 1, seed: 7),
      greaterThan(1500),
    );
  });

  test('slow answers alone do not make a clock look unsure', () {
    ClockSample probe(int at, int there, int back) => ClockSample(
      clientSentAtMicros: at,
      hostTimeMicros: at + there,
      clientReceivedAtMicros: at + there + back,
    );
    final estimator = ClockSyncEstimator()
      ..add(probe(0, 2000, 90000))
      ..add(probe(100000, 2000, 2000))
      ..add(probe(200000, 2100, 2000))
      ..add(probe(300000, 2000, 2100));
    expect(
      estimator.jitterMicros,
      lessThan(ClockSyncEstimator.unsureAboveMicros),
    );
    final shaky = ClockSyncEstimator()
      ..add(probe(0, 2000, 90000))
      ..add(probe(100000, 80000, 2000))
      ..add(probe(200000, 2000, 70000));
    expect(
      shaky.jitterMicros,
      greaterThan(ClockSyncEstimator.unsureAboveMicros),
    );
  });
}
