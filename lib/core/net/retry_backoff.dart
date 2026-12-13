/// Pauses between connection attempts (#152).
///
/// When a host hiccups, every device of the room notices at the same moment.
/// A fixed pause would bring them all back at the same moment as well; the
/// pause therefore grows with every failed attempt and is spread at random
/// ("equal jitter": half of it fixed, half of it random).
library;

import 'dart:math';

/// Exponential back-off with jitter.
final class RetryBackoff {
  /// Creates the rule: the first pause is around [base], it doubles with
  /// every further attempt and never exceeds [max].
  RetryBackoff({
    this.base = const Duration(milliseconds: 800),
    this.max = const Duration(seconds: 10),
    Random? random,
  }) : _random = random ?? Random();

  /// Upper bound of the pause after the first failed attempt.
  final Duration base;

  /// Upper bound of every pause.
  final Duration max;

  final Random _random;

  /// The longest pause after [attempt] failed attempts (1 = the first).
  Duration ceilingFor(int attempt) {
    // 2^20 × base is far beyond every sensible [max]: no overflow.
    final doublings = attempt < 1
        ? 0
        : attempt > 20
        ? 20
        : attempt - 1;
    final micros = base.inMicroseconds * (1 << doublings);
    return micros > max.inMicroseconds ? max : Duration(microseconds: micros);
  }

  /// The pause before the next attempt, after [attempt] failed ones: between
  /// half of [ceilingFor] and all of it.
  Duration delayFor(int attempt) {
    final ceiling = ceilingFor(attempt).inMicroseconds;
    final half = ceiling ~/ 2;
    return Duration(
      microseconds: half + (_random.nextDouble() * (ceiling - half)).round(),
    );
  }
}
