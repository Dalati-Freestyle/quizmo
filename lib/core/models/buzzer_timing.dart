/// How long the host waits around a buzzer (#236).
library;

import 'package:equatable/equatable.dart';

/// One adjustable wait with its default and its limits, in milliseconds.
enum BuzzerWait {
  /// After the first press, for presses made earlier on slower devices.
  grace(standard: 350, min: 100, max: 2000),

  /// How far ahead the moment of the release is sent.
  lead(standard: 1500, min: 500, max: 5000),

  /// How long a silent device may hold up the release.
  ready(standard: 3000, min: 500, max: 10000),

  /// After the time limit, for presses and answers under way.
  expiry(standard: 1000, min: 200, max: 5000);

  const BuzzerWait({
    required this.standard,
    required this.min,
    required this.max,
  });

  final int standard;
  final int min;
  final int max;

  /// What somebody typed: `null` unless it is a whole number in the limits.
  int? parse(String text) {
    final value = int.tryParse(text.trim());
    return value == null || value < min || value > max ? null : value;
  }
}

/// The waits of a host device. A setting of the device, never of a quiz.
final class BuzzerTiming extends Equatable {
  /// The defaults, except for [millis]; numbers beyond the limits are moved
  /// to the nearest valid one.
  BuzzerTiming([Map<BuzzerWait, int> millis = const {}])
    : _millis = {
        for (final wait in BuzzerWait.values)
          wait: (millis[wait] ?? wait.standard).clamp(wait.min, wait.max),
      };

  final Map<BuzzerWait, int> _millis;

  int millisOf(BuzzerWait wait) => _millis[wait]!;

  Duration operator [](BuzzerWait wait) =>
      Duration(milliseconds: millisOf(wait));

  /// The same waits, but [wait] takes [millis].
  BuzzerTiming copyWith(BuzzerWait wait, int millis) =>
      BuzzerTiming({..._millis, wait: millis});

  bool get isDefault => this == BuzzerTiming();

  @override
  List<Object?> get props => [
    for (final wait in BuzzerWait.values) _millis[wait],
  ];
}
