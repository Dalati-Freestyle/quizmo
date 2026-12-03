/// Pure logic of the score / chip progress chart (#77): series per team or
/// player, the chosen range of questions and a readable value axis.
library;

import 'dart:math' as math;

import 'package:equatable/equatable.dart';

import 'json.dart';

/// The score of one team (or player in solo games) after every question.
final class ProgressSeries extends Equatable {
  const ProgressSeries({
    required this.id,
    required this.name,
    required this.isTeam,
    required this.values,
    this.colorValue,
    this.eliminatedAt,
  });

  factory ProgressSeries.fromJson(JsonMap json) => ProgressSeries(
    id: json.readString('id'),
    name: json.readString('name'),
    isTeam: json.readBool('isTeam'),
    colorValue: json.readIntOrNull('colorValue'),
    eliminatedAt: json.readIntOrNull('eliminatedAt'),
    values: [
      for (final value in json['values'] as List? ?? const [])
        value == null ? null : (value as num).toInt(),
    ],
  );

  final String id;
  final String name;
  final bool isTeam;

  /// Score after question `n` at index `n`; index 0 is the start. `null`
  /// where the team (or player) did not take part, drawn as a gap.
  final List<int?> values;

  /// 32 bit ARGB of the team colour, `null` for players without a team.
  final int? colorValue;

  /// Question a poker team went out at (0: unknown).
  final int? eliminatedAt;

  /// The last known value.
  int? get last => values.lastWhere((v) => v != null, orElse: () => null);

  JsonMap toJson() => {
    'id': id,
    'name': name,
    'isTeam': isTeam,
    if (colorValue != null) 'colorValue': colorValue,
    if (eliminatedAt != null) 'eliminatedAt': eliminatedAt,
    'values': values,
  };

  @override
  List<Object?> get props => [
    id,
    name,
    isTeam,
    values,
    colorValue,
    eliminatedAt,
  ];
}

/// One point of the chart: [series] at question [phase].
typedef ChartPoint = ({int phase, int value});

/// The chart of [series] limited to the questions [start] to [end]
/// (inclusive, 0 = start of the game).
final class ScoreChartWindow {
  ScoreChartWindow(this.series, {required this.start, required this.end})
    : assert(start <= end);

  /// The whole game of [series].
  factory ScoreChartWindow.all(List<ProgressSeries> series) =>
      ScoreChartWindow(series, start: 0, end: phaseCount(series) - 1);

  /// Number of phases (start plus played questions) of [series].
  static int phaseCount(List<ProgressSeries> series) =>
      series.fold(1, (count, s) => math.max(count, s.values.length));

  final List<ProgressSeries> series;
  final int start;
  final int end;

  /// [start] and [end] clamped to the game; at least one question apart when
  /// the game has one.
  ScoreChartWindow clamped() {
    final last = phaseCount(series) - 1;
    final from = start.clamp(0, last);
    final to = end.clamp(from, last);
    return ScoreChartWindow(series, start: from, end: to);
  }

  /// The visible points of [s], split into runs without gaps.
  List<List<ChartPoint>> runsOf(ProgressSeries s) {
    final runs = <List<ChartPoint>>[];
    var current = <ChartPoint>[];
    for (var phase = start; phase <= end; phase++) {
      final value = phase < s.values.length ? s.values[phase] : null;
      if (value == null) {
        if (current.isNotEmpty) runs.add(current);
        current = [];
      } else {
        current.add((phase: phase, value: value));
      }
    }
    if (current.isNotEmpty) runs.add(current);
    return runs;
  }

  Iterable<int> get _visibleValues sync* {
    for (final s in series) {
      for (
        var phase = start;
        phase <= end && phase < s.values.length;
        phase++
      ) {
        if (s.values[phase] case final value?) yield value;
      }
    }
  }

  /// The value axis of the window: round steps that include every visible
  /// value (and 0 when it is close), so a big jump outside the window never
  /// flattens the rest.
  ChartAxis get axis {
    final values = _visibleValues.toList();
    if (values.isEmpty) return const ChartAxis(0, 10, 2);
    return ChartAxis.nice(values.reduce(math.min), values.reduce(math.max));
  }

  /// Values of every series at [phase] and the change to the question before
  /// (`null` without a value there).
  List<({ProgressSeries series, int? value, int? change})> at(int phase) => [
    for (final s in series)
      () {
        final value = phase < s.values.length ? s.values[phase] : null;
        final before = phase > 0 && phase - 1 < s.values.length
            ? s.values[phase - 1]
            : null;
        return (
          series: s,
          value: value,
          change: value == null || before == null ? null : value - before,
        );
      }(),
  ];
}

/// A value axis from [min] to [max] in steps of [step].
final class ChartAxis extends Equatable {
  const ChartAxis(this.min, this.max, this.step);

  /// Round bounds and about five steps around [low]..[high].
  factory ChartAxis.nice(int low, int high) {
    var from = low.toDouble();
    var to = high.toDouble();
    // Include 0 when it does not squeeze the data into a sliver.
    if (from > 0 && from <= (to - from)) from = 0;
    if (to < 0 && -to <= (to - from)) to = 0;
    if (from == to) {
      from -= 1;
      to += 1;
    }
    final step = _niceStep((to - from) / 5);
    return ChartAxis(
      (from / step).floor() * step,
      (to / step).ceil() * step,
      step,
    );
  }

  final num min;
  final num max;
  final num step;

  /// The tick values from [min] to [max].
  List<num> get ticks => [
    for (var tick = min; tick <= max + step / 1000; tick += step) tick,
  ];

  /// Position of [value] between 0 (bottom, [min]) and 1 (top, [max]).
  double fraction(num value) =>
      max == min ? 0.5 : ((value - min) / (max - min)).toDouble();

  static num _niceStep(double raw) {
    if (raw <= 1) return 1;
    final magnitude = math.pow(10, (math.log(raw) / math.ln10).floor());
    for (final factor in [1, 2, 2.5, 5, 10]) {
      final step = factor * magnitude;
      if (step >= raw) {
        return step == step.roundToDouble() ? step.round() : step;
      }
    }
    return 10 * magnitude;
  }

  @override
  List<Object?> get props => [min, max, step];
}
