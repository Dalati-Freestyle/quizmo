import '../../core/models/app_release.dart';
import 'self_update_result.dart';

export 'self_update_result.dart';

/// Browsers cannot install apps; they link to the release page instead.
bool get selfUpdateSupported => false;

/// Never called where [selfUpdateSupported] is false.
Future<SelfUpdateOutcome> installRelease(
  AppRelease release, {
  void Function(double? progress)? onProgress,
}) => throw const SelfUpdateException('Auf diesem Gerät nicht verfügbar');
