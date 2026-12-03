/// How strongly a player device vibrates when the player is expected to act
/// (#84). Pure data, so that the patterns can be tested.
library;

enum VibrationStrength {
  off([], 0),
  light([120], 80),
  normal([200, 100, 200], 170),
  strong([400, 150, 400, 150, 400], 255);

  const VibrationStrength(this.pattern, this.amplitude);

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
  String get labelKey => switch (this) {
    off => 'Aus',
    light => 'Leicht',
    normal => 'Normal',
    strong => 'Stark',
  };
}
