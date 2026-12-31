/// NTP style clock synchronisation between a client and the embedded host.
///
/// ## Why this exists
///
/// A buzzer race is decided in single digit milliseconds. Ordering the presses
/// by the moment their packet reaches the host would simply crown whoever sits
/// closest to the access point. Instead every client measures how far its own
/// clock runs ahead of the host clock and reports that offset with each press,
/// so the host can project all presses onto one common timeline.
///
/// ## Sign convention
///
/// `clockOffset = clientClock - hostClock`
///
/// A **positive** offset means the client clock is ahead of the host clock,
/// hence `hostTimestamp = clientTimestamp - clockOffset` (architecture Rule 3).
library;

import 'dart:math';

import 'package:equatable/equatable.dart';

import '../models/json.dart';
import 'clock.dart';

/// A single completed round trip against the host clock.
///
/// The three timestamps correspond to Cristian's algorithm:
///
/// ```text
/// t0 ── client sends ──────────────►
///                                    t1 host stamps the request
/// t2 ◄──────────── client receives ──
/// ```
final class ClockSample extends Equatable {
  /// Creates a sample from the three measured instants.
  const ClockSample({
    required this.clientSentAtMicros,
    required this.hostTimeMicros,
    required this.clientReceivedAtMicros,
  });

  /// Restores a sample from [json] plus the locally measured arrival time.
  factory ClockSample.fromResponse(
    JsonMap json, {
    required int clientReceivedAtMicros,
  }) => ClockSample(
    clientSentAtMicros: json.readInt('clientSentAtMicros'),
    hostTimeMicros: json.readInt('hostTimeMicros'),
    clientReceivedAtMicros: clientReceivedAtMicros,
  );

  /// `t0` — client clock when the probe was sent.
  final int clientSentAtMicros;

  /// `t1` — host clock when the probe was handled.
  final int hostTimeMicros;

  /// `t2` — client clock when the response arrived.
  final int clientReceivedAtMicros;

  /// Full round trip time of this probe.
  int get roundTripMicros => clientReceivedAtMicros - clientSentAtMicros;

  /// Estimated one way latency, assuming a symmetric path.
  Duration get oneWayLatency => Duration(microseconds: roundTripMicros ~/ 2);

  /// How far the client clock runs ahead of the host clock.
  ///
  /// The client midpoint `(t0 + t2) / 2` approximates the client clock at the
  /// instant the host stamped `t1`.
  int get clockOffsetMicros =>
      ((clientSentAtMicros + clientReceivedAtMicros) ~/ 2) - hostTimeMicros;

  @override
  List<Object?> get props => [
    clientSentAtMicros,
    hostTimeMicros,
    clientReceivedAtMicros,
  ];

  @override
  String toString() =>
      'ClockSample(rtt: ${formatMicrosAsMillis(roundTripMicros)}, '
      'offset: ${formatSignedMicrosAsMillis(clockOffsetMicros)})';
}

/// Keeps a sliding window of [ClockSample]s and exposes the best estimate.
///
/// Like NTP, the sample with the **lowest round trip time** wins: a fast probe
/// had the least opportunity to be distorted by queueing delay, so its
/// symmetric path assumption is the most trustworthy one. Between probes that
/// are about as fast the newer one wins, because clocks drift apart.
final class ClockSyncEstimator {
  /// Creates an estimator that keeps the probes of the last [window].
  ClockSyncEstimator({
    this.window = const Duration(seconds: 80),
    NowMicros now = steadyNowMicros,
  }) : _now = now;

  /// How long a probe counts, measured back from the newest one.
  final Duration window;

  /// A spread of the fastest probes beyond this makes the estimate unsure.
  static const unsureAboveMicros = 10000;

  final NowMicros _now;
  final List<ClockSample> _samples = <ClockSample>[];
  ClockSample? _best;

  /// How far two clocks may drift apart within the window, plus the
  /// resolution of a browser's clock.
  static const _driftAllowanceMicros = 10000;

  /// Whether [a] and [b] cannot both be true: the real offset lies within half
  /// a round trip of a probe, so one of the clocks stood still or was set in
  /// between.
  static bool _contradict(ClockSample a, ClockSample b) =>
      (a.clockOffsetMicros - b.clockOffsetMicros).abs() >
      (a.roundTripMicros + b.roundTripMicros) ~/ 2 + _driftAllowanceMicros;

  /// Adds [sample] and recomputes the current best estimate. Probes from
  /// before a jump of one of the clocks are forgotten.
  void add(ClockSample sample) {
    if (_best case final best? when _contradict(best, sample)) reset();
    _samples.add(sample);
    final now = sample.clientReceivedAtMicros;
    _samples.removeWhere(
      (old) => now - old.clientReceivedAtMicros > window.inMicroseconds,
    );
    // Clocks drift by up to 50 millionths, which counts like a longer way.
    int cost(ClockSample sample) =>
        sample.roundTripMicros + (now - sample.clientReceivedAtMicros) ~/ 10000;
    _best = _samples.reduce((a, b) => cost(b) <= cost(a) ? b : a);
  }

  /// Whether at least one probe completed.
  bool get isSynced => _best != null;

  /// The probe currently used for the estimate.
  ClockSample? get bestSample => _best;

  /// All retained probes, oldest first.
  List<ClockSample> get samples => List.unmodifiable(_samples);

  /// Current `client - host` offset; zero while unsynchronised.
  int get clockOffsetMicros => _best?.clockOffsetMicros ?? 0;

  /// Round trip time of the best probe; zero while unsynchronised.
  ///
  /// Browsers count whole milliseconds, so a fast network measures 0: that is
  /// a probe too and must not look like none.
  int get roundTripMicros => switch (_best) {
    null => 0,
    final best => max(1, best.roundTripMicros),
  };

  /// Estimated one way latency of the best probe.
  Duration get latency => Duration(microseconds: roundTripMicros ~/ 2);

  /// Spread between the offsets of the three fastest probes. Slow ones say
  /// nothing: a phone that saves power delays many answers, and the estimate
  /// is good all the same. A large value means that it is shaky.
  int get jitterMicros {
    if (_samples.length < 2) return 0;
    final fastest = [..._samples]
      ..sort((a, b) => a.roundTripMicros.compareTo(b.roundTripMicros));
    final offsets = [
      for (final sample in fastest.take(3)) sample.clockOffsetMicros,
    ]..sort();
    return offsets.last - offsets.first;
  }

  /// Projects the local timestamp [localMicros] onto the host timeline.
  int toHostTimestamp(int localMicros) => localMicros - clockOffsetMicros;

  /// The current instant, expressed on the host timeline.
  int get hostNowMicros => toHostTimestamp(_now());

  /// Drops every retained probe.
  void reset() {
    _samples.clear();
    _best = null;
  }
}
