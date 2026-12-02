/// Outcomes of a self-update attempt (#86).
library;

/// What happened after the download was verified.
enum SelfUpdateOutcome {
  /// The installer runs; on Windows the app closes right after.
  installerStarted,

  /// Android first needs "Install unknown apps" for Quizmo; the system
  /// settings are open, the user retries afterwards.
  needsInstallPermission,
}

/// A failed self-update with a translatable reason.
final class SelfUpdateException implements Exception {
  const SelfUpdateException(this.messageKey, [this.args = const []]);

  final String messageKey;
  final List<Object> args;

  @override
  String toString() => 'SelfUpdateException($messageKey, $args)';
}
