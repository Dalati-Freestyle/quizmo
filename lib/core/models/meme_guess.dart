/// "Wer war's?" in a Meme-Party: while a meme is rated, everybody guesses who
/// made it. Chosen by the host for the session, never part of the quiz.
library;

import 'package:equatable/equatable.dart';

import 'json.dart';

/// How the guesses on one meme ended, public with the result of its round.
final class MemeGuessResult extends Equatable {
  /// Creates the outcome.
  const MemeGuessResult({this.right = const [], this.points = 0});

  /// Restores the outcome from [json].
  factory MemeGuessResult.fromJson(JsonMap json) => MemeGuessResult(
    right: json.readStringList('right'),
    points: json.readInt('points'),
  );

  /// Points a right guess gives unless the host changes them.
  static const defaultPoints = 1;

  /// The most points a right guess can give.
  static const maxPoints = 1000;

  /// Fewest memes in a round worth a guess: with two players everybody knows
  /// whose meme the other one is.
  static const minMemes = 3;

  /// The players who knew the author.
  final List<String> right;

  /// Points each of them got; 0 when it was only for fun.
  final int points;

  /// The outcome for a meme of [author] after the host merged player [source]
  /// into [target]. Nobody guesses the own meme, not even like this.
  MemeGuessResult withPlayerMerged(
    String source,
    String target, {
    required String author,
  }) => MemeGuessResult(
    right: {for (final id in right) id == source ? target : id}
        .where((id) => id != author)
        .toList(),
    points: points,
  );

  /// Serializes the outcome.
  JsonMap toJson() => {'right': right, 'points': points};

  @override
  List<Object?> get props => [right, points];
}
