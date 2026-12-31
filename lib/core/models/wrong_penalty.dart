/// What a wrong answer costs, set once for the whole quiz.
library;

import 'package:equatable/equatable.dart';

import 'json.dart';

/// The points a wrong answer takes away (quiz schema 32).
///
/// Without one the scoring rule of the question decides, on a Jeopardy board
/// the points of the row. A Daily Double always costs its wager.
sealed class WrongPenalty extends Equatable {
  /// Const constructor for the sealed hierarchy.
  const WrongPenalty();

  /// Restores a penalty from [json].
  ///
  /// Deserialization boundary: the only place that maps wire tags to types.
  static WrongPenalty fromJson(JsonMap json) => switch (json.readString(
    'type',
  )) {
    FixedPenalty._type => FixedPenalty(json.readInt('points')),
    QuestionSharePenalty._type => QuestionSharePenalty(json.readInt('percent')),
    TotalSharePenalty._type => TotalSharePenalty(json.readInt('percent')),
    final unknown => throw JsonContractException('Unknown penalty "$unknown".'),
  };

  /// Restores an optional penalty.
  static WrongPenalty? fromJsonOrNull(JsonMap? json) =>
      json == null ? null : fromJson(json);

  /// Points to take away, never negative: [questionPoints] is what a right
  /// answer would have earned (before hints), [total] what the participant
  /// has right now.
  int cost({required int questionPoints, required int total});

  /// Problems of the setting; empty when it is valid.
  List<String> get validationErrors;

  /// Serializes the penalty.
  JsonMap toJson();
}

/// Always the same number of points.
final class FixedPenalty extends WrongPenalty {
  /// Creates a penalty of [points].
  const FixedPenalty(this.points);

  static const _type = 'fixed';

  /// Largest penalty.
  static const maxPoints = 1000000;

  /// Points a wrong answer costs.
  final int points;

  @override
  int cost({required int questionPoints, required int total}) => points;

  @override
  List<String> get validationErrors => [
    if (points < 1 || points > maxPoints)
      'Der Punktabzug muss zwischen 1 und 1000000 Punkten liegen.',
  ];

  @override
  JsonMap toJson() => {'type': _type, 'points': points};

  @override
  List<Object?> get props => [points];
}

/// A share of the points the question would have earned.
final class QuestionSharePenalty extends WrongPenalty {
  /// Creates a penalty of [percent] of the question's points.
  const QuestionSharePenalty(this.percent);

  static const _type = 'questionPercent';

  /// Share in percent (1–100).
  final int percent;

  @override
  int cost({required int questionPoints, required int total}) =>
      _share(questionPoints, percent);

  @override
  List<String> get validationErrors => _percentErrors(percent);

  @override
  JsonMap toJson() => {'type': _type, 'percent': percent};

  @override
  List<Object?> get props => [percent];
}

/// A share of the points the participant (with teams: the team) has. Who has
/// no points loses none.
final class TotalSharePenalty extends WrongPenalty {
  /// Creates a penalty of [percent] of the own points.
  const TotalSharePenalty(this.percent);

  static const _type = 'totalPercent';

  /// Share in percent (1–100).
  final int percent;

  @override
  int cost({required int questionPoints, required int total}) =>
      _share(total, percent);

  @override
  List<String> get validationErrors => _percentErrors(percent);

  @override
  JsonMap toJson() => {'type': _type, 'percent': percent};

  @override
  List<Object?> get props => [percent];
}

int _share(int points, int percent) =>
    points <= 0 ? 0 : (points * percent / 100).round();

List<String> _percentErrors(int percent) => [
  if (percent < 1 || percent > 100)
    'Der Punktabzug muss zwischen 1 und 100 Prozent liegen.',
];
