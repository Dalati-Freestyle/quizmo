/// Pluggable point rules for the quiz engine.
///
/// Rules are a `sealed` hierarchy: adding a new rule forces every exhaustive
/// `switch` in the code base to be revisited, and scoring itself is resolved by
/// polymorphic dispatch rather than by branching on string identifiers
/// (architecture Rule 2).
library;

import 'package:equatable/equatable.dart';

import '../models/joker.dart';
import '../models/json.dart';
import '../models/meme_game.dart';
import '../models/wrong_penalty.dart';

/// The immutable outcome of applying a [ScoringRule] to one submission.
final class ScoreDelta extends Equatable {
  /// Creates a delta worth [points], annotated with a human readable [reason].
  const ScoreDelta(this.points, {this.reason = ''});

  /// A delta that leaves the score untouched.
  static const ScoreDelta zero = ScoreDelta(0);

  /// Signed amount added to the participant's total.
  final int points;

  /// Short explanation rendered in the host's score feed.
  final String reason;

  /// Combines two deltas, concatenating their reasons.
  ScoreDelta operator +(ScoreDelta other) => ScoreDelta(
    points + other.points,
    reason: [reason, other.reason].where((part) => part.isNotEmpty).join(' + '),
  );

  @override
  List<Object?> get props => [points, reason];

  /// The points with their sign, e.g. `+100` or `-5`.
  String get signedPoints => '${points >= 0 ? '+' : ''}$points';

  @override
  String toString() => '$signedPoints${reason.isEmpty ? '' : ' ($reason)'}';
}

/// Everything a [ScoringRule] is allowed to look at.
///
/// The context deliberately contains only primitives: it decouples rules from
/// the question hierarchy so that a rule can be reused by any question kind.
final class ScoringContext extends Equatable {
  /// Creates a context for a single evaluated submission.
  const ScoringContext({
    required this.isCorrect,
    required this.elapsed,
    required this.timeLimit,
    this.rank = 0,
    this.attempt = 1,
  });

  /// Whether the submission was judged correct.
  final bool isCorrect;

  /// Time between the round start and the submission, on the host timeline.
  final Duration elapsed;

  /// Budget configured on the question.
  final Duration timeLimit;

  /// Zero based position among all competing submissions; `0` is the fastest.
  final int rank;

  /// One based attempt counter, used by rules that punish repeated guesses.
  final int attempt;

  /// The same submission, had it been right.
  ScoringContext asCorrect() => ScoringContext(
    isCorrect: true,
    elapsed: elapsed,
    timeLimit: timeLimit,
    rank: rank,
    attempt: attempt,
  );

  /// Fraction of [timeLimit] that was still available, clamped to `[0, 1]`.
  double get remainingFraction {
    if (timeLimit <= Duration.zero) return 0;
    final remaining = timeLimit - elapsed;
    if (remaining <= Duration.zero) return 0;
    return (remaining.inMicroseconds / timeLimit.inMicroseconds).clamp(
      0.0,
      1.0,
    );
  }

  @override
  List<Object?> get props => [isCorrect, elapsed, timeLimit, rank, attempt];
}

/// Base type of every point rule.
sealed class ScoringRule extends Equatable {
  /// Const constructor so rules can be embedded in `const` question banks.
  const ScoringRule();

  /// Stable wire tag of this rule.
  String get typeId;

  /// Short label rendered on the host dashboard.
  String get label;

  /// Returns the points awarded for the submission described by [context].
  ScoreDelta evaluate(ScoringContext context);

  /// Serializes the rule including its configuration.
  JsonMap toJson();

  /// Restores a rule from [json].
  ///
  /// This is a deserialization boundary; it is the only place allowed to map
  /// wire tags onto Dart types.
  static ScoringRule fromJson(JsonMap json) =>
      switch (json.readString('type')) {
        FixedPointsRule._type => FixedPointsRule.fromJson(json),
        SpeedBonusRule._type => SpeedBonusRule.fromJson(json),
        FirstBuzzerRule._type => FirstBuzzerRule.fromJson(json),
        final unknown => throw JsonContractException(
          'Unknown scoring rule "$unknown".',
        ),
      };
}

/// Awards a constant amount, regardless of how fast the answer arrived.
final class FixedPointsRule extends ScoringRule {
  /// Creates a rule worth [correctPoints] on success.
  const FixedPointsRule({this.correctPoints = 10, this.wrongPoints = 0});

  /// Restores the rule from [json].
  factory FixedPointsRule.fromJson(JsonMap json) => FixedPointsRule(
    correctPoints: json.readInt('correctPoints'),
    wrongPoints: json.readInt('wrongPoints'),
  );

  static const String _type = 'fixed';

  /// Points granted for a correct submission.
  final int correctPoints;

  /// Points granted (usually negative or zero) for a wrong submission.
  final int wrongPoints;

  @override
  String get typeId => _type;

  @override
  String get label => 'Fixed $correctPoints pts';

  @override
  ScoreDelta evaluate(ScoringContext context) => context.isCorrect
      ? ScoreDelta(correctPoints, reason: 'correct')
      : ScoreDelta(wrongPoints, reason: 'wrong');

  @override
  JsonMap toJson() => {
    'type': _type,
    'correctPoints': correctPoints,
    'wrongPoints': wrongPoints,
  };

  @override
  List<Object?> get props => [correctPoints, wrongPoints];
}

/// Awards a base amount plus a bonus proportional to the remaining time.
final class SpeedBonusRule extends ScoringRule {
  /// Creates a rule worth `basePoints + maxSpeedBonus` for an instant answer.
  const SpeedBonusRule({
    this.basePoints = 10,
    this.maxSpeedBonus = 10,
    this.wrongPoints = 0,
  });

  /// Restores the rule from [json].
  factory SpeedBonusRule.fromJson(JsonMap json) => SpeedBonusRule(
    basePoints: json.readInt('basePoints'),
    maxSpeedBonus: json.readInt('maxSpeedBonus'),
    wrongPoints: json.readInt('wrongPoints'),
  );

  static const String _type = 'speedBonus';

  /// Guaranteed amount for any correct submission.
  final int basePoints;

  /// Additional amount granted for an answer given at `t = 0`.
  final int maxSpeedBonus;

  /// Points granted for a wrong submission.
  final int wrongPoints;

  @override
  String get typeId => _type;

  @override
  String get label => '$basePoints pts + up to $maxSpeedBonus speed';

  @override
  ScoreDelta evaluate(ScoringContext context) {
    if (!context.isCorrect) return ScoreDelta(wrongPoints, reason: 'wrong');
    final bonus = (maxSpeedBonus * context.remainingFraction).round();
    return ScoreDelta(
      basePoints + bonus,
      reason: bonus > 0 ? 'correct, +$bonus speed' : 'correct',
    );
  }

  @override
  JsonMap toJson() => {
    'type': _type,
    'basePoints': basePoints,
    'maxSpeedBonus': maxSpeedBonus,
    'wrongPoints': wrongPoints,
  };

  @override
  List<Object?> get props => [basePoints, maxSpeedBonus, wrongPoints];
}

/// Rewards the latency adjusted buzzer ranking and punishes a missed steal.
final class FirstBuzzerRule extends ScoringRule {
  /// Creates a buzzer rule worth [points] for the fastest correct answer.
  const FirstBuzzerRule({
    this.points = 15,
    this.penalty = -5,
    this.rankDecay = 5,
  });

  /// Restores the rule from [json].
  factory FirstBuzzerRule.fromJson(JsonMap json) => FirstBuzzerRule(
    points: json.readInt('points'),
    penalty: json.readInt('penalty'),
    rankDecay: json.readInt('rankDecay'),
  );

  static const String _type = 'firstBuzzer';

  /// Amount granted to the fastest buzzer (`rank == 0`).
  final int points;

  /// Amount subtracted when a player buzzes but fails to answer.
  final int penalty;

  /// Amount removed per rank for players who take over after a miss.
  final int rankDecay;

  @override
  String get typeId => _type;

  @override
  String get label => '$points pts, $penalty on miss';

  @override
  ScoreDelta evaluate(ScoringContext context) {
    if (!context.isCorrect) {
      return ScoreDelta(penalty, reason: 'buzzed but missed');
    }
    final awarded = (points - rankDecay * context.rank)
        .clamp(0, points)
        .toInt();
    return ScoreDelta(
      awarded,
      reason: context.rank == 0
          ? 'fastest buzzer'
          : 'buzzer #${context.rank + 1}',
    );
  }

  @override
  JsonMap toJson() => {
    'type': _type,
    'points': points,
    'penalty': penalty,
    'rankDecay': rankDecay,
  };

  @override
  List<Object?> get props => [points, penalty, rankDecay];
}

/// The points [rule] gives, with the [penalty] of the quiz for a wrong answer.
///
/// [total] is what the participant has before this answer. Its share of the
/// question counts what a right answer would have earned at that moment
/// (speed bonus, buzzer rank); hints never make a miss cheaper.
ScoreDelta evaluateSubmission(
  ScoringRule rule,
  ScoringContext context, {
  WrongPenalty? penalty,
  int total = 0,
}) {
  if (context.isCorrect || penalty == null) return rule.evaluate(context);
  final cost = penalty.cost(
    questionPoints: rule.evaluate(context.asCorrect()).points,
    total: total,
  );
  return ScoreDelta(-cost, reason: 'wrong');
}

ScoreDelta evaluateAccuracy(
  ScoringRule rule,
  ScoringContext context,
  double accuracy, {
  WrongPenalty? penalty,
  int total = 0,
}) {
  final delta = evaluateSubmission(
    rule,
    context,
    penalty: penalty,
    total: total,
  );
  return accuracy > 0 && accuracy < 1
      ? ScoreDelta(
          (delta.points * accuracy).round(),
          reason: '${(accuracy * 100).round()}% accuracy',
        )
      : delta;
}

/// Lowers the points of a successful answer by the cost of the hints shown
/// before it was given.
///
/// Hints only reduce what the answer would have earned, never below 0: wrong
/// answers and their penalties are left to the [ScoringRule].
ScoreDelta applyHintDeduction(ScoreDelta delta, int deduction) {
  if (delta.points <= 0 || deduction <= 0) return delta;
  final points = delta.points - deduction;
  return ScoreDelta(
    points < 0 ? 0 : points,
    reason: '${delta.reason}, -$deduction hints',
  );
}

/// Positive points of an answer scaled to [share] (step by step picture
/// reveal, #100: the more was visible, the less it earns). Penalties stay.
ScoreDelta applyRevealShare(ScoreDelta delta, double share) {
  if (delta.points <= 0 || share >= 1) return delta;
  return ScoreDelta(
    (delta.points * share).round(),
    reason: '${delta.reason}, ${(share * 100).round()}% picture',
  );
}

/// [applyRevealShare] as a method, for chains of deductions.
extension RevealShare on ScoreDelta {
  ScoreDelta revealed(double share) => applyRevealShare(this, share);
}

/// The points of a team's answer under the joker [covering] it (schema 20):
/// a [DoublePointsJoker] doubles positive points and, with `doublePenalty`,
/// penalties too. Every other joker leaves the points alone.
ScoreDelta applyJoker(ScoreDelta delta, Joker? covering) => switch (covering) {
  DoublePointsJoker(:final doublePenalty)
      when delta.points > 0 || (doublePenalty && delta.points < 0) =>
    ScoreDelta(
      delta.points * 2,
      reason: [
        delta.reason,
        'x2 joker',
      ].where((part) => part.isNotEmpty).join(', '),
    ),
  _ => delta,
};

// The stake has already been deducted when betting. Only a fully correct
// answer returns twice the stake; a miss or no answer returns nothing.
int pokerChipPayout({required int wager, required bool isCorrect}) =>
    isCorrect ? wager * 2 : 0;

/// Chips a poker team gets back when its answer is settled, given the joker
/// [covering] it in this question (see `JokerState.coveringJoker`).
///
/// The stake has already been deducted, so the result is added to the
/// balance; a negative result costs chips beyond the stake (the caller keeps
/// the balance at 0 or above).
/// * no joker: [pokerChipPayout],
/// * [CreditJoker]: a miss only costs `maxLoss` chips of the stake,
/// * [ForcedStakeJoker]: a miss costs `lossFactor` times the stake.
int pokerSettlement({
  required int wager,
  required bool isCorrect,
  Joker? covering,
}) {
  final payout = pokerChipPayout(wager: wager, isCorrect: isCorrect);
  if (isCorrect) return payout;
  return switch (covering) {
    CreditJoker(:final maxLoss) => wager - (maxLoss < wager ? maxLoss : wager),
    ForcedStakeJoker(:final lossFactor) => -wager * (lossFactor - 1),
    DoublePointsJoker() ||
    ReduceOptionsJoker() ||
    ExtraTimeJoker() ||
    AudienceJoker() ||
    null => payout,
  };
}

/// Shares of the points in a "Biggest Snowflake" round.
///
/// [answerKeys] maps each participant to the canonical key of their answer;
/// equal keys are the same answer. The rarest answer earns the full share.
/// With [graded] the share falls linearly with every step of falling
/// uniqueness until the most common answer earns nothing; otherwise only the
/// rarest answer scores.
///
/// Answers that are equally rare share a step, so a tie for the rarest answer
/// rewards everyone in it. When at least two participants answered and all of
/// them gave the same answer, nobody is unique and nobody scores.
Map<String, double> snowflakeShares(
  Map<String, String> answerKeys, {
  required bool graded,
}) {
  final sizes = <String, int>{};
  for (final key in answerKeys.values) {
    sizes[key] = (sizes[key] ?? 0) + 1;
  }
  if (sizes.length == 1 && answerKeys.length > 1) {
    return {for (final id in answerKeys.keys) id: 0};
  }
  final steps = sizes.values.toSet().toList()..sort();
  double shareOf(int size) {
    final step = steps.indexOf(size);
    if (step == 0) return 1;
    return graded ? 1 - step / (steps.length - 1) : 0;
  }

  return {
    for (final entry in answerKeys.entries)
      entry.key: shareOf(sizes[entry.value]!),
  };
}

// Meme-Party (#116) ----------------------------------------------------------

/// The ratings one meme received.
typedef MemeTally = ({int likes, int neutrals, int dislikes, int buddies});

/// Counts the ratings of [authorId]'s meme: a voter who gave the meme the
/// Meme Buddy counts as a buddy ([MemeScoring.buddyLikes] likes) instead of
/// the own rating.
MemeTally tallyMeme(
  String authorId,
  Map<String, MemeVote> votes,
  Map<String, String> buddies,
) {
  var likes = 0;
  var neutrals = 0;
  var dislikes = 0;
  var buddyCount = 0;
  final voters = {
    ...votes.keys,
    for (final entry in buddies.entries)
      if (entry.value == authorId) entry.key,
  };
  for (final voter in voters) {
    if (voter == authorId) continue;
    if (buddies[voter] == authorId) {
      buddyCount++;
      continue;
    }
    switch (votes[voter]) {
      case MemeVote.like:
        likes++;
      case MemeVote.neutral:
        neutrals++;
      case MemeVote.dislike:
        dislikes++;
      case null:
        break;
    }
  }
  return (
    likes: likes,
    neutrals: neutrals,
    dislikes: dislikes,
    buddies: buddyCount,
  );
}

/// The approval share of a meme: (likes + [buddyLikes] × buddies − dislikes)
/// divided by the [possibleVoters] (everybody but the author), at least 0.
/// Buddies can lift it above 1.
double memeApproval(
  MemeTally tally,
  int possibleVoters, {
  required double buddyLikes,
}) {
  if (possibleVoters <= 0) return 0;
  final approval =
      (tally.likes + buddyLikes * tally.buddies - tally.dislikes) /
      possibleVoters;
  return approval < 0 ? 0 : approval;
}

/// What the author of a meme gets for a round:
///
/// base points (likes, neutrals, dislikes, a buddy worth
/// [MemeScoring.buddyLikes] likes)
/// × (1 + multiplier × approval share)
/// × the share of the other memes the author rated
/// × (1 − buddy malus) when the author gave no Meme Buddy.
///
/// Rounded to whole points.
int memeRoundPoints({
  required MemeTally tally,
  required int possibleVoters,
  required MemeScoring scoring,
  required double ratedShare,
  required bool gaveBuddy,
}) {
  final base =
      (tally.likes + scoring.buddyLikes * tally.buddies) * scoring.like +
      tally.neutrals * scoring.neutral +
      tally.dislikes * scoring.dislike;
  final approval = memeApproval(
    tally,
    possibleVoters,
    buddyLikes: scoring.buddyLikes,
  );
  final factor = 1 + scoring.multiplier * approval;
  final malus = gaveBuddy ? 1 : 1 - scoring.buddyMalusPercent / 100;
  return (base * factor * ratedShare.clamp(0, 1) * malus).round();
}
