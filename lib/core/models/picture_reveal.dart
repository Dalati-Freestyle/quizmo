/// A picture that is uncovered step by step while a question runs (quiz
/// schema 23, #100). It belongs to the question, so it works with every
/// question kind and format.
library;

import 'package:equatable/equatable.dart';

import 'json.dart';

/// How the picture is hidden at the start.
enum PictureRevealMode {
  /// Large blocks that get finer.
  pixelate,

  /// Strong blur that clears up.
  blur,

  /// Tiles that appear one after the other.
  tiles,

  /// A small section in the middle that zooms out to the whole picture.
  zoom;

  static PictureRevealMode fromName(String name) => values.firstWhere(
    (mode) => mode.name == name,
    orElse: () =>
        throw JsonContractException('Unknown picture reveal mode "$name".'),
  );
}

/// Settings of the step by step reveal of the question's picture (its first
/// image). The steps follow the host clock from the start of the answer
/// clock; [steps] stages are shown before the original.
final class PictureReveal extends Equatable {
  const PictureReveal({
    this.mode = PictureRevealMode.pixelate,
    this.duration,
    this.steps = 8,
    this.deductPoints = false,
  });

  factory PictureReveal.fromJson(JsonMap json) => PictureReveal(
    mode: PictureRevealMode.fromName(json.readString('mode')),
    duration: switch (json.readIntOrNull('durationMs')) {
      final ms? => Duration(milliseconds: ms),
      null => null,
    },
    steps: json.readInt('steps'),
    deductPoints: json.readBool('deductPoints', orElse: false),
  );

  /// Default duration without a time limit and without an own duration.
  static const fallbackDuration = Duration(seconds: 30);

  final PictureRevealMode mode;

  /// How long the reveal takes; `null` = the time limit of the question.
  final Duration? duration;

  /// Number of hidden stages before the original (2–20).
  final int steps;

  /// Whether a correct answer earns less the more of the picture was
  /// visible when it was given (at most a quarter less... down to a quarter
  /// of the points when everything was visible).
  final bool deductPoints;

  /// Smallest share of the points a correct answer keeps with
  /// [deductPoints].
  static const minimumShare = 0.25;

  /// The duration of the reveal for a question with [timeLimit].
  Duration totalFor(Duration timeLimit) =>
      duration ?? (timeLimit > Duration.zero ? timeLimit : fallbackDuration);

  /// Stage on screen after [elapsed] of [total]: 0 (most hidden) up to
  /// [steps] (the original).
  int stageAt(Duration elapsed, Duration total) {
    if (total <= Duration.zero || elapsed >= total) return steps;
    if (elapsed <= Duration.zero) return 0;
    final stage = (elapsed.inMicroseconds * steps) ~/ total.inMicroseconds;
    return stage > steps ? steps : stage;
  }

  /// Share of the points kept by a correct answer given after [elapsed].
  double pointShareAt(Duration elapsed, Duration total) {
    if (!deductPoints) return 1;
    final revealed = stageAt(elapsed, total) / steps;
    return 1 - (1 - minimumShare) * revealed;
  }

  List<String> get validationErrors => [
    if (steps < 2 || steps > 20)
      'Das schrittweise Aufdecken braucht 2 bis 20 Stufen.',
    if (duration != null &&
        (duration! < const Duration(seconds: 2) ||
            duration! > const Duration(minutes: 30)))
      'Das Aufdecken dauert zwischen 2 Sekunden und 30 Minuten.',
  ];

  JsonMap toJson() => {
    'mode': mode.name,
    'durationMs': duration?.inMilliseconds,
    'steps': steps,
    'deductPoints': deductPoints,
  };

  @override
  List<Object?> get props => [mode, duration, steps, deductPoints];
}

/// Picture formats the host can turn into reveal stages.
const revealablePictureTypes = {'image/jpeg', 'image/png', 'image/webp'};

/// Reads the optional reveal settings of a question.
PictureReveal? readPictureReveal(JsonMap json) =>
    switch (json.readObjectOrNull('pictureReveal')) {
      final value? => PictureReveal.fromJson(value),
      null => null,
    };
