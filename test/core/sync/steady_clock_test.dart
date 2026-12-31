/// The game's clock runs evenly whatever happens to the system clock (#233).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/sync/clock.dart';
import 'package:quizmo/core/sync/clock_sync.dart';

/// A probe over a symmetric path to a host whose clock lags by [offset].
ClockSample probe(int at, {required int offset, int roundTrip = 4000}) =>
    ClockSample(
      clientSentAtMicros: at,
      hostTimeMicros: at + roundTrip ~/ 2 - offset,
      clientReceivedAtMicros: at + roundTrip,
    );

void main() {
  test('the steady clock starts at the system clock and never goes back', () {
    expect((steadyNowMicros() - systemNowMicros()).abs(), lessThan(1000000));
    var last = steadyNowMicros();
    for (var i = 0; i < 1000; i++) {
      final now = steadyNowMicros();
      expect(now, greaterThanOrEqualTo(last));
      last = now;
    }
  });

  test('a saved game never lies in the future of the steady clock', () {
    final before = steadyNowMicros();
    steadyAtLeast(before - 1000000);
    expect(steadyNowMicros() - before, lessThan(1000000));
    final saved = steadyNowMicros() + 5000000;
    steadyAtLeast(saved);
    expect(steadyNowMicros(), greaterThanOrEqualTo(saved));
  });

  test('a probe that contradicts the older ones replaces them', () {
    final estimator = ClockSyncEstimator()
      ..add(probe(0, offset: 500, roundTrip: 1000))
      ..add(probe(1000000, offset: 700));
    expect(estimator.samples, hasLength(2));
    // One of the clocks stood still for two seconds, and this probe is slow.
    estimator.add(probe(2000000, offset: -2000000, roundTrip: 60000));
    expect(estimator.samples, hasLength(1));
    expect(estimator.clockOffsetMicros, -2000000);
  });

  test('a merely delayed answer does not throw away good probes', () {
    final estimator = ClockSyncEstimator()..add(probe(0, offset: 0));
    // 300 ms on the way back only: looks like an offset of 150 ms.
    estimator.add(
      const ClockSample(
        clientSentAtMicros: 1000000,
        hostTimeMicros: 1002000,
        clientReceivedAtMicros: 1304000,
      ),
    );
    expect(estimator.samples, hasLength(2));
    expect(estimator.clockOffsetMicros, 0);
  });
}
