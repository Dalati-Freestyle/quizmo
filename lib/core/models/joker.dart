/// Jokers: one-off helps a team may play once per game (quiz schema 12;
/// jokers for standard and Jeopardy quizzes since schema 20).
///
/// Whether a quiz has jokers, and which, is decided when the quiz is created;
/// a quiz without entries has none. Each kind states the formats it can be
/// played in ([Joker.isSupportedBy]); format code never names concrete kinds.
library;

import 'package:equatable/equatable.dart';

import 'json.dart';
import 'quiz_format.dart';

/// Base type of every joker a quiz can offer.
sealed class Joker extends Equatable {
  /// Const constructor for the sealed hierarchy.
  const Joker({this.usesPerTeam = 1});

  /// How often every team may play this joker in one game.
  final int usesPerTeam;

  /// Stable identifier inside a quiz; one joker per kind.
  String get id;

  /// Whether the joker is aimed at another team.
  bool get needsTarget;

  /// Whether the joker is played after the category is announced but before
  /// the question is revealed. A poker session with such a joker announces
  /// the category of every question first (`PokerState.questionHidden`).
  bool get beforeReveal;

  /// Whether this joker can be played in [format].
  bool isSupportedBy(QuizFormat format);

  /// Whether the joker is played while the answers are open (standard and
  /// Jeopardy jokers) instead of in the poker betting.
  bool get playedWhileAnswering;

  /// Serializes the joker including its configuration.
  JsonMap toJson();

  /// Problems of the configuration in [format]; empty when it is valid.
  List<String> validationErrors(QuizFormat format) => [
    if (!isSupportedBy(format))
      'Der Joker "$id" ist im Format ${format.label} nicht spielbar.',
    if (usesPerTeam < 1 || usesPerTeam > 99)
      'Ein Joker muss 1 bis 99 Mal pro Team einsetzbar sein.',
  ];

  /// Restores a joker from [json].
  ///
  /// Deserialization boundary: the only place that maps wire tags to types.
  static Joker fromJson(JsonMap json) => switch (json.readString('type')) {
    CreditJoker._type => CreditJoker(
      usesPerTeam: json.readIntOrNull('usesPerTeam') ?? 1,
      maxLoss: json.readInt('maxLoss'),
    ),
    ForcedStakeJoker._type => ForcedStakeJoker(
      usesPerTeam: json.readIntOrNull('usesPerTeam') ?? 1,
      stake: json.readInt('stake'),
      cost: json.readInt('cost'),
      lossFactor: json.readInt('lossFactor'),
    ),
    DoublePointsJoker._type => DoublePointsJoker(
      usesPerTeam: json.readIntOrNull('usesPerTeam') ?? 1,
      doublePenalty: json.readBool('doublePenalty', orElse: false),
    ),
    ReduceOptionsJoker._type => ReduceOptionsJoker(
      usesPerTeam: json.readIntOrNull('usesPerTeam') ?? 1,
    ),
    ExtraTimeJoker._type => ExtraTimeJoker(
      usesPerTeam: json.readIntOrNull('usesPerTeam') ?? 1,
      seconds: json.readInt('seconds'),
    ),
    AudienceJoker._type => AudienceJoker(
      usesPerTeam: json.readIntOrNull('usesPerTeam') ?? 1,
    ),
    final unknown => throw JsonContractException('Unknown joker "$unknown".'),
  };

  /// Tags of the jokers that exist since quiz schema 25.
  static const Set<String> schema25Types = {
    ExtraTimeJoker._type,
    AudienceJoker._type,
  };

  /// Tags of the jokers that exist since quiz schema 20.
  static const Set<String> schema20Types = {
    DoublePointsJoker._type,
    ReduceOptionsJoker._type,
  };
}

/// Defensive poker joker "Kredit": if the stake is lost, the bank carries the
/// loss except for [maxLoss] chips.
///
/// Played once the question is revealed, while the betting is open.
final class CreditJoker extends Joker {
  /// Creates the credit joker.
  const CreditJoker({super.usesPerTeam, this.maxLoss = 1});

  static const String _type = 'credit';

  /// Chips the team loses at most when its answer is wrong.
  final int maxLoss;

  @override
  String get id => _type;

  @override
  bool get needsTarget => false;

  @override
  bool get beforeReveal => false;

  @override
  bool get playedWhileAnswering => false;

  @override
  bool isSupportedBy(QuizFormat format) => switch (format) {
    PokerFormat() => true,
    StandardFormat() ||
    JeopardyFormat() ||
    SnowflakeFormat() ||
    KnockoutFormat() ||
    MemeFormat() => false,
  };

  @override
  List<String> validationErrors(QuizFormat format) => [
    ...super.validationErrors(format),
    if (maxLoss < 0) 'Der Kredit-Joker braucht einen Restverlust ab 0.',
  ];

  @override
  JsonMap toJson() => {
    'type': _type,
    'usesPerTeam': usesPerTeam,
    'maxLoss': maxLoss,
  };

  @override
  List<Object?> get props => [usesPerTeam, maxLoss];
}

/// Aggressive poker joker "Zwangseinsatz": forces another team to bet [stake].
///
/// The attacker pays [cost] chips. A correct answer of the target pays as
/// usual (twice the stake back); a miss costs [lossFactor] times the stake.
/// Played after the category is announced and before the question is
/// revealed; the target's stake is then locked.
final class ForcedStakeJoker extends Joker {
  /// Creates the forced stake joker.
  const ForcedStakeJoker({
    super.usesPerTeam,
    this.stake = 3,
    this.cost = 2,
    this.lossFactor = 2,
  });

  static const String _type = 'forcedStake';

  /// Stake the target has to bet (all-in when it has fewer chips).
  final int stake;

  /// Chips the attacker pays when playing the joker.
  final int cost;

  /// Multiple of the stake the target loses with a wrong answer.
  final int lossFactor;

  @override
  String get id => _type;

  @override
  bool get needsTarget => true;

  @override
  bool get beforeReveal => true;

  @override
  bool get playedWhileAnswering => false;

  @override
  bool isSupportedBy(QuizFormat format) => switch (format) {
    PokerFormat() => true,
    StandardFormat() ||
    JeopardyFormat() ||
    SnowflakeFormat() ||
    KnockoutFormat() ||
    MemeFormat() => false,
  };

  @override
  List<String> validationErrors(QuizFormat format) => [
    ...super.validationErrors(format),
    if (stake < 1) 'Der Angriffs-Joker braucht einen Zwangseinsatz ab 1.',
    if (cost < 0) 'Der Angriffs-Joker darf nicht weniger als 0 Chips kosten.',
    if (lossFactor < 1 || lossFactor > 10)
      'Der Verlustfaktor des Angriffs-Jokers muss zwischen 1 und 10 liegen.',
  ];

  @override
  JsonMap toJson() => {
    'type': _type,
    'usesPerTeam': usesPerTeam,
    'stake': stake,
    'cost': cost,
    'lossFactor': lossFactor,
  };

  @override
  List<Object?> get props => [usesPerTeam, stake, cost, lossFactor];
}

/// Joker "Doppelte Punkte" for standard and Jeopardy quizzes (schema 20).
///
/// Played by a team before it answers (while the answers are open); the
/// points it earns with this question count twice. With [doublePenalty] a
/// penalty counts twice as well. Never on a Daily Double, whose wager
/// already is the team's bet.
final class DoublePointsJoker extends Joker {
  /// Creates the double points joker.
  const DoublePointsJoker({super.usesPerTeam, this.doublePenalty = false});

  static const String _type = 'doublePoints';

  /// Whether negative points (penalties) are doubled too.
  final bool doublePenalty;

  @override
  String get id => _type;

  @override
  bool get needsTarget => false;

  @override
  bool get beforeReveal => false;

  @override
  bool get playedWhileAnswering => true;

  @override
  bool isSupportedBy(QuizFormat format) => switch (format) {
    StandardFormat() || JeopardyFormat() => true,
    PokerFormat() ||
    SnowflakeFormat() ||
    KnockoutFormat() ||
    MemeFormat() => false,
  };

  @override
  JsonMap toJson() => {
    'type': _type,
    'usesPerTeam': usesPerTeam,
    'doublePenalty': doublePenalty,
  };

  @override
  List<Object?> get props => [usesPerTeam, doublePenalty];
}

/// Joker "Antworten reduzieren" for standard and Jeopardy quizzes (schema 20).
///
/// Hides part of the wrong options for the playing team only. Whether and
/// how a question can be reduced is decided by the question itself
/// (`Question.reducibleOptionIds`); the joker never names question kinds.
final class ReduceOptionsJoker extends Joker {
  /// Creates the reduce options joker.
  const ReduceOptionsJoker({super.usesPerTeam});

  static const String _type = 'reduceOptions';

  @override
  String get id => _type;

  @override
  bool get needsTarget => false;

  @override
  bool get beforeReveal => false;

  @override
  bool get playedWhileAnswering => true;

  @override
  bool isSupportedBy(QuizFormat format) => switch (format) {
    StandardFormat() || JeopardyFormat() || KnockoutFormat() => true,
    PokerFormat() || SnowflakeFormat() || MemeFormat() => false,
  };

  @override
  JsonMap toJson() => {'type': _type, 'usesPerTeam': usesPerTeam};

  @override
  List<Object?> get props => [usesPerTeam];
}

/// Joker "Zusatzzeit" (schema 25): the playing team gets [seconds] more to
/// answer; the others close at the normal time limit. Only for questions
/// with a time limit.
final class ExtraTimeJoker extends Joker {
  const ExtraTimeJoker({super.usesPerTeam, this.seconds = 15});

  static const String _type = 'extraTime';

  /// Extra answer time of the playing team.
  final int seconds;

  @override
  String get id => _type;
  @override
  bool get needsTarget => false;
  @override
  bool get beforeReveal => false;
  @override
  bool get playedWhileAnswering => true;
  @override
  bool isSupportedBy(QuizFormat format) => switch (format) {
    StandardFormat() || JeopardyFormat() || KnockoutFormat() => true,
    PokerFormat() || SnowflakeFormat() || MemeFormat() => false,
  };
  @override
  List<String> validationErrors(QuizFormat format) => [
    ...super.validationErrors(format),
    if (seconds < 5 || seconds > 300)
      'Die Zusatzzeit muss zwischen 5 und 300 Sekunden liegen.',
  ];
  @override
  JsonMap toJson() => {
    'type': _type,
    'usesPerTeam': usesPerTeam,
    'seconds': seconds,
  };
  @override
  List<Object?> get props => [usesPerTeam, seconds];
}

/// Joker "Publikumsjoker" (schema 25): the playing team sees how the answers
/// given so far are distributed, without names. Only for questions with a
/// finite answer set (`Question.supportsUniqueness`); only the playing team
/// receives the distribution.
final class AudienceJoker extends Joker {
  const AudienceJoker({super.usesPerTeam});

  static const String _type = 'audience';

  @override
  String get id => _type;
  @override
  bool get needsTarget => false;
  @override
  bool get beforeReveal => false;
  @override
  bool get playedWhileAnswering => true;
  @override
  bool isSupportedBy(QuizFormat format) => switch (format) {
    StandardFormat() || JeopardyFormat() || KnockoutFormat() => true,
    PokerFormat() || SnowflakeFormat() || MemeFormat() => false,
  };
  @override
  JsonMap toJson() => {'type': _type, 'usesPerTeam': usesPerTeam};
  @override
  List<Object?> get props => [usesPerTeam];
}

/// One joker played in the question on stage.
final class JokerPlay extends Equatable {
  /// Creates a record of [teamId] playing [jokerId] (on [targetTeamId]).
  const JokerPlay({
    required this.jokerId,
    required this.teamId,
    this.targetTeamId,
    this.paidChips = 0,
    this.hiddenOptionIds = const [],
    this.audience = const {},
  });

  /// Restores a play from [json].
  factory JokerPlay.fromJson(JsonMap json) => JokerPlay(
    jokerId: json.readString('jokerId'),
    teamId: json.readString('teamId'),
    targetTeamId: json.readStringOrNull('targetTeamId'),
    paidChips: json.readIntOrNull('paidChips') ?? 0,
    hiddenOptionIds: json['hiddenOptionIds'] == null
        ? const []
        : json.readStringList('hiddenOptionIds'),
    audience: json['audience'] == null ? const {} : json.readIntMap('audience'),
  );

  /// Played joker.
  final String jokerId;

  /// Team that played it.
  final String teamId;

  /// Team it is aimed at, if the joker needs one.
  final String? targetTeamId;

  /// Chips the playing team paid; refunded when the question is cancelled.
  final int paidChips;

  /// Options hidden for the playing team ([ReduceOptionsJoker]). They tell
  /// wrong answers, so only that team receives them (`JokerState.forGuests`).
  final List<String> hiddenOptionIds;

  /// Answer → count of the answers given before an [AudienceJoker] was
  /// played; only the playing team receives it.
  final Map<String, int> audience;

  /// Teams this play covers: the player and its target.
  Set<String> get teamIds => {teamId, ?targetTeamId};

  /// Serializes the play.
  JsonMap toJson() => {
    'jokerId': jokerId,
    'teamId': teamId,
    if (targetTeamId != null) 'targetTeamId': targetTeamId,
    'paidChips': paidChips,
    if (hiddenOptionIds.isNotEmpty) 'hiddenOptionIds': hiddenOptionIds,
    if (audience.isNotEmpty) 'audience': audience,
  };

  /// The play without its hidden options (for everybody but the player).
  JokerPlay get public => hiddenOptionIds.isEmpty && audience.isEmpty
      ? this
      : JokerPlay(
          jokerId: jokerId,
          teamId: teamId,
          targetTeamId: targetTeamId,
          paidChips: paidChips,
        );

  @override
  List<Object?> get props => [
    jokerId,
    teamId,
    targetTeamId,
    paidChips,
    hiddenOptionIds,
    audience,
  ];
}

/// Live bookkeeping of the jokers of a session.
final class JokerState extends Equatable {
  /// Creates the joker state.
  const JokerState({
    required this.jokers,
    this.used = const {},
    this.plays = const [],
  });

  /// Restores the state from [json].
  factory JokerState.fromJson(JsonMap json) => JokerState(
    jokers: json.readList('jokers', Joker.fromJson),
    used: {
      for (final entry in json.readObject('used').entries)
        entry.key: (entry.value! as Map<String, Object?>).map(
          (key, value) => MapEntry(key, (value! as num).toInt()),
        ),
    },
    plays: json.readList('plays', JokerPlay.fromJson),
  );

  /// Jokers of the quiz.
  final List<Joker> jokers;

  /// Uses so far: team id → joker id → count.
  final Map<String, Map<String, int>> used;

  /// Jokers played in the question on stage.
  final List<JokerPlay> plays;

  /// The joker with [id], or `null`.
  Joker? jokerById(String id) =>
      jokers.where((joker) => joker.id == id).firstOrNull;

  /// How often [teamId] may still play [joker].
  int remainingFor(String teamId, Joker joker) =>
      joker.usesPerTeam - (used[teamId]?[joker.id] ?? 0);

  /// Whether [teamId] already takes part in a joker of this question.
  bool involves(String teamId) =>
      plays.any((play) => play.teamIds.contains(teamId));

  /// The joker that covers [teamId] in this question: one it played itself
  /// (e.g. a credit) or one aimed at it (a forced stake), else `null`.
  ///
  /// A team takes part in one joker per question at most ([involves]).
  Joker? coveringJoker(String teamId) {
    for (final play in plays) {
      final joker = jokerById(play.jokerId);
      if (joker == null) continue;
      if (joker.needsTarget
          ? play.targetTeamId == teamId
          : play.teamId == teamId) {
        return joker;
      }
    }
    return null;
  }

  /// Options hidden for [teamId] in this question by a [ReduceOptionsJoker].
  Set<String> hiddenOptionsFor(String? teamId) => {
    for (final play in plays)
      if (play.teamId == teamId) ...play.hiddenOptionIds,
  };

  /// Extra answer time of [teamId] from an [ExtraTimeJoker] in this question.
  Duration extraTimeFor(String? teamId) {
    var seconds = 0;
    for (final play in plays) {
      if (play.teamId != teamId) continue;
      if (jokerById(play.jokerId) case ExtraTimeJoker(seconds: final extra)) {
        seconds += extra;
      }
    }
    return Duration(seconds: seconds);
  }

  /// The longest extra time of any team in this question.
  Duration get maxExtraTime => plays
      .map((play) => extraTimeFor(play.teamId))
      .fold(Duration.zero, (a, b) => a > b ? a : b);

  /// The answer distribution an [AudienceJoker] showed [teamId], if any.
  Map<String, int>? audienceFor(String? teamId) {
    for (final play in plays) {
      if (play.teamId == teamId && play.audience.isNotEmpty) {
        return play.audience;
      }
    }
    return null;
  }

  /// What a guest of [viewerTeamId] may see: hidden options only of the own
  /// team (they reveal wrong answers).
  JokerState forGuests([String? viewerTeamId]) => copyWith(
    plays: [
      for (final play in plays)
        play.teamId == viewerTeamId ? play : play.public,
    ],
  );

  /// The play aimed at [teamId] in this question, if any.
  JokerPlay? playAimedAt(String teamId) =>
      plays.where((play) => play.targetTeamId == teamId).firstOrNull;

  /// Returns a copy with selected fields replaced.
  JokerState copyWith({
    Map<String, Map<String, int>>? used,
    List<JokerPlay>? plays,
  }) => JokerState(
    jokers: jokers,
    used: used ?? this.used,
    plays: plays ?? this.plays,
  );

  /// Books [play] as one use of its joker.
  JokerState withPlay(JokerPlay play) => copyWith(
    used: {
      ...used,
      play.teamId: {
        ...?used[play.teamId],
        play.jokerId: (used[play.teamId]?[play.jokerId] ?? 0) + 1,
      },
    },
    plays: [...plays, play],
  );

  /// Takes [play] back, including its use.
  JokerState withoutPlay(JokerPlay play) => copyWith(
    used: {
      ...used,
      play.teamId: {
        ...?used[play.teamId],
        play.jokerId: (used[play.teamId]?[play.jokerId] ?? 1) - 1,
      },
    },
    plays: [...plays]..remove(play),
  );

  /// Serializes the state.
  JsonMap toJson() => {
    'jokers': jokers.map((joker) => joker.toJson()).toList(growable: false),
    'used': used,
    'plays': plays.map((play) => play.toJson()).toList(growable: false),
  };

  @override
  List<Object?> get props => [jokers, used, plays];
}
