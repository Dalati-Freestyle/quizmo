/// When the buzzer of a round opens (#231): for everybody at the same instant
/// of the host clock, whatever their connection.
library;

import 'package:equatable/equatable.dart';

import 'json.dart';

/// One release of the buzzer: first the devices report that they show the
/// question and measured their clock, then the host sets the moment and sends
/// it ahead. Public, except [missingPlayerIds].
final class BuzzerRelease extends Equatable {
  /// Creates a release.
  const BuzzerRelease({
    required this.run,
    this.opensAtMicros,
    this.missingPlayerIds = const {},
  });

  /// Restores the release from [json].
  factory BuzzerRelease.fromJson(JsonMap json) => BuzzerRelease(
    run: json.readInt('run'),
    opensAtMicros: json.readIntOrNull('opensAtMicros'),
    missingPlayerIds: json['missingPlayerIds'] == null
        ? const {}
        : json.readStringList('missingPlayerIds').toSet(),
  );

  /// Tells releases apart, also of the same question.
  final int run;

  /// When the buzzer opens on the host clock; `null` while devices are still
  /// getting ready.
  final int? opensAtMicros;

  /// Whose device did not report in time (host only).
  final Set<String> missingPlayerIds;

  /// Whether the host still waits for devices.
  bool get isWaiting => opensAtMicros == null;

  /// Whether nobody may press yet at [hostMicros].
  bool holdsAt(int hostMicros) =>
      opensAtMicros == null || hostMicros < opensAtMicros!;

  /// What guests may know.
  BuzzerRelease forGuests() => missingPlayerIds.isEmpty
      ? this
      : BuzzerRelease(run: run, opensAtMicros: opensAtMicros);

  /// Serializes the release.
  JsonMap toJson() => {
    'run': run,
    'opensAtMicros': ?opensAtMicros,
    if (missingPlayerIds.isNotEmpty)
      'missingPlayerIds': missingPlayerIds.toList(growable: false),
  };

  @override
  List<Object?> get props => [run, opensAtMicros, missingPlayerIds];
}
