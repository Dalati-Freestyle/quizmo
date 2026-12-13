/// Progress of long library work (imports, migrations, #125): a step with a
/// label and, where it is known, how far it got. Reported through the zone,
/// so deep code (the media store writing picture after picture) reports
/// without every caller passing a callback along.
library;

import 'dart:async';

/// What a long operation is doing right now.
final class ProgressStep {
  const ProgressStep(this.label, {this.done = 0, this.total = 0});

  /// German message key of the step.
  final String label;
  final int done;

  /// 0 while the amount is unknown.
  final int total;

  /// Share done (0–1), `null` while unknown.
  double? get fraction => total <= 0 ? null : (done / total).clamp(0.0, 1.0);
}

typedef ProgressListener = void Function(ProgressStep step);

abstract final class Progress {
  static const _key = #quizmoProgress;

  /// Runs [work]; every [report] inside reaches [listener].
  static Future<T> run<T>(
    ProgressListener listener,
    Future<T> Function() work,
  ) => runZoned(work, zoneValues: {_key: listener});

  /// Reports [step] to the surrounding [run], if any.
  static void report(ProgressStep step) =>
      (Zone.current[_key] as ProgressListener?)?.call(step);
}
