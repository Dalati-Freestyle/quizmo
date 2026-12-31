/// A bonus for drawing seldom in a Meme-Party: whoever stays with the first
/// template gets it whole. Chosen by the host for the session, never part of
/// the quiz.
library;

import 'package:equatable/equatable.dart';

import 'json.dart';

/// The bonus somebody got, public with the result of the round.
final class MemeRerollBonus extends Equatable {
  /// Creates the bonus.
  const MemeRerollBonus({required this.rerolls, required this.points});

  /// Restores the bonus from [json].
  factory MemeRerollBonus.fromJson(JsonMap json) => MemeRerollBonus(
    rerolls: json.readInt('rerolls'),
    points: json.readInt('points'),
  );

  /// Points for the first template unless the host changes them.
  static const defaultPoints = 2;

  /// The most points the first template can give.
  static const maxPoints = 1000;

  /// What is left of the [full] bonus after [rerolls] new templates: half of
  /// it (rounded down) after one, nothing after more.
  static int pointsFor(int rerolls, {required int full}) => switch (rerolls) {
    0 => full,
    1 => full ~/ 2,
    _ => 0,
  };

  /// How often the author had drawn again.
  final int rerolls;

  /// Points the author got for it.
  final int points;

  /// Serializes the bonus.
  JsonMap toJson() => {'rerolls': rerolls, 'points': points};

  @override
  List<Object?> get props => [rerolls, points];
}
