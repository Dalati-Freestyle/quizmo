/// Injectable clock used by the engine, the sync layer and their tests.
library;

import 'dart:math';

/// Returns the current time in microseconds since the Unix epoch.
///
/// Every time dependent component takes this typedef instead of calling
/// [DateTime.now] directly, which keeps scoring and buzzer ordering
/// deterministically testable.
typedef NowMicros = int Function();

/// The clock of the device, backed by [DateTime.now]. It jumps when somebody
/// or the operating system sets it: only for dates people read or files keep.
/// Everything that measures or orders uses [steadyNowMicros] (#233).
int systemNowMicros() => DateTime.now().microsecondsSinceEpoch;

int _steadyBase = systemNowMicros();
final Stopwatch _steadyWatch = Stopwatch()..start();

/// The default [NowMicros] of the game: aligned with the system clock once,
/// then running evenly whatever happens to that clock.
///
/// It may stand still while the device sleeps. `QuizClient` notices that and
/// measures the clock again before a press counts.
int steadyNowMicros() => _steadyBase + _steadyWatch.elapsedMicroseconds;

/// Moves [steadyNowMicros] forward to [micros] if it is earlier: a saved game
/// goes on after its last moment even when the clock was set back meanwhile.
/// Only before a game starts, never while one runs.
void steadyAtLeast(int micros) {
  final missing = micros - steadyNowMicros();
  if (missing > 0) _steadyBase += missing;
}

/// [steadyNowMicros] as a [DateTime], for durations between two moments.
DateTime steadyNow() => DateTime.fromMicrosecondsSinceEpoch(steadyNowMicros());

/// Formats [micros] as a compact millisecond string such as `12.4 ms`.
String formatMicrosAsMillis(int micros) =>
    '${(micros / Duration.microsecondsPerMillisecond).toStringAsFixed(1)} ms';

/// Formats [micros] as a signed millisecond string such as `+12.4 ms`.
String formatSignedMicrosAsMillis(int micros) =>
    '${micros >= 0 ? '+' : ''}${formatMicrosAsMillis(micros)}';

final Random _random = Random();

/// Creates a short, collision resistant identifier prefixed with [prefix].
///
/// Identifiers only have to be unique within a single hosted session, so a
/// timestamp plus a random suffix is sufficient and avoids a `uuid` dependency.
String newId(String prefix) {
  final stamp = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  final noise = _random.nextInt(1 << 20).toRadixString(36).padLeft(4, '0');
  return '$prefix-$stamp$noise';
}
