/// Outcome of a vibration request.
enum VibrationResult {
  /// The device vibrates (as far as the platform tells).
  done,

  /// The browser refused, e.g. before the first tap on the page or while the
  /// page is hidden.
  blocked,

  /// This device or browser cannot vibrate (iOS, desktop).
  unavailable,
}

/// Why the vibration settings are disabled on this device, or `null`.
enum VibrationSupport { available, unavailableOnIos, unavailable }
