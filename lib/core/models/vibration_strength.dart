/// How strongly a player device vibrates when the player is expected to act
/// (#84), and the short cues for what happened to an answer. Pure data, so
/// that the patterns can be tested.
library;

/// A vibration: the pattern and how hard the motor runs.
///
/// The four [values] are the strengths a player can choose; they are also
/// the pattern of "Du bist dran". [cue] gives the pattern of a
/// [VibrationCue] in one of these strengths.
final class VibrationStrength {
  const VibrationStrength._(this.name, this.pattern, this.amplitude);

  /// Never vibrates.
  static const off = VibrationStrength._('off', [], 0);
  static const light = VibrationStrength._('light', [120], 80);
  static const normal = VibrationStrength._('normal', [200, 100, 200], 170);
  static const strong = VibrationStrength._('strong', [
    400,
    150,
    400,
    150,
    400,
  ], 255);

  /// The strengths a player can choose, weakest first.
  static const values = [off, light, normal, strong];

  /// Stored name of a strength; `strength/cue` for the pattern of a cue.
  final String name;

  /// Alternating on/off durations in milliseconds, starting with "on".
  /// Browsers know no amplitude, so the strength lies in duration and count.
  final List<int> pattern;

  /// Amplitude (1–255) for devices that can control it (Android).
  final int amplitude;

  /// The default of a new device.
  static const fallback = normal;

  static VibrationStrength fromName(String? name) =>
      values.firstWhere((value) => value.name == name, orElse: () => fallback);

  /// Message key of the label.
  String get labelKey => switch (name) {
    'off' => 'Aus',
    'light' => 'Leicht',
    'strong' => 'Stark',
    _ => 'Normal',
  };

  /// The vibration of [cue] in this strength: its own rhythm, longer and
  /// harder the stronger the player wants it. "Aus" stays silent.
  VibrationStrength cue(VibrationCue cue) {
    final step = values.indexWhere((value) => value.name == name);
    if (step <= 0) return off;
    return VibrationStrength._(
      '$name/${cue.name}',
      cue._patterns[step - 1],
      amplitude,
    );
  }

  @override
  String toString() => 'VibrationStrength.$name';
}

/// Short signals that tell a player what happened to their answer, each
/// with a rhythm of its own so they can be told apart without looking.
enum VibrationCue {
  /// The answer is logged in: one short tick.
  answerLocked([
    [30],
    [50],
    [80],
  ]),

  /// The answer was right: two quick pulses, the second one longer.
  right([
    [40, 60, 80],
    [60, 70, 120],
    [90, 80, 180],
  ]),

  /// The answer was wrong: one long buzz.
  wrong([
    [250],
    [350],
    [500],
  ]);

  const VibrationCue(this._patterns);

  /// The patterns for light, normal and strong.
  final List<List<int>> _patterns;
}
