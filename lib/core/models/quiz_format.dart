/// The playing format of a quiz.
///
/// A format decides *how the question bank is presented and played*; the
/// questions themselves stay ordinary [Question]s. Modelled as a sealed union
/// so every consumer has to handle a newly added format (architecture Rule 2).
library;

import 'package:equatable/equatable.dart';

import 'jeopardy.dart';
import 'json.dart';
import 'meme.dart';
import 'snowflake.dart';
import 'wrong_penalty.dart';

/// When standard quizzes publish solutions, verdicts and standings to guests.
enum SolutionRevealMode {
  afterEachQuestion,
  atEnd;

  /// Restores the mode from its serialized name.
  static SolutionRevealMode fromName(String name) =>
      SolutionRevealMode.values.firstWhere(
        (mode) => mode.name == name,
        orElse: () => throw JsonContractException(
          'Unknown solution reveal mode "$name".',
        ),
      );
}

/// Base type of every quiz format.
sealed class QuizFormat extends Equatable {
  /// Const constructor for the sealed hierarchy.
  const QuizFormat();

  /// Short label shown in the quiz library and the editor.
  String get label;

  /// What a wrong answer costs in the whole quiz (schema 32); `null` when the
  /// scoring rule of each question decides. A Jeopardy board has its own
  /// ([JeopardyBoard.wrongPenalty]); formats without minus points have none.
  WrongPenalty? get wrongPenalty => null;

  /// Serializes the format including its configuration.
  JsonMap toJson();

  /// Restores a format from [json].
  ///
  /// Deserialization boundary: the only place that maps wire tags to types.
  static QuizFormat fromJson(JsonMap json) => switch (json.readString('type')) {
    StandardFormat._type => StandardFormat(
      revealMode: SolutionRevealMode.fromName(
        json.readStringOrNull('revealMode') ?? 'afterEachQuestion',
      ),
      wrongPenalty: WrongPenalty.fromJsonOrNull(
        json.readObjectOrNull('wrongPenalty'),
      ),
    ),
    PokerFormat._type => PokerFormat(
      startingChips: json.readInt('startingChips'),
      minStake: json.readIntOrNull('minStake') ?? 0,
      maxStake: json.readIntOrNull('maxStake'),
    ),
    JeopardyFormat._type => JeopardyFormat(
      JeopardyBoard.fromJson(json.readObject('board')),
    ),
    SnowflakeFormat._type => SnowflakeFormat(
      scoring: SnowflakeScoring.fromName(json.readString('scoring')),
    ),
    KnockoutFormat.type => KnockoutFormat(
      lives: json.readInt('lives'),
      wrongPenalty: WrongPenalty.fromJsonOrNull(
        json.readObjectOrNull('wrongPenalty'),
      ),
    ),
    MemeFormat.type => MemeFormat(
      sets: json.readList('sets', MemeSetRef.fromJson),
      rounds: json.readInt('rounds'),
      writeSeconds: json.readInt('writeSeconds'),
      voteSeconds: json.readInt('voteSeconds'),
      rerolls: json.readInt('rerolls'),
      extraTexts: json.readInt('extraTexts'),
      weights: switch (json.readObjectOrNull('weights')) {
        null => const {},
        final weights => {
          for (final id in weights.keys) id: weights.readInt(id),
        },
      },
    ),
    final unknown => throw JsonContractException(
      'Unknown quiz format "$unknown".',
    ),
  };
}

/// A plain, ordered list of questions played one after the other.
final class StandardFormat extends QuizFormat {
  /// Creates the standard format.
  const StandardFormat({
    this.revealMode = SolutionRevealMode.afterEachQuestion,
    this.wrongPenalty,
  });

  @override
  final WrongPenalty? wrongPenalty;

  /// Timing of public solutions and score feedback.
  final SolutionRevealMode revealMode;

  static const String _type = 'standard';

  @override
  String get label => 'Standard';

  @override
  JsonMap toJson() => {
    'type': _type,
    'revealMode': revealMode.name,
    if (wrongPenalty != null) 'wrongPenalty': wrongPenalty!.toJson(),
  };

  @override
  List<Object?> get props => [revealMode, wrongPenalty];
}

/// A board of categories and point levels; the teams pick the cells.
final class JeopardyFormat extends QuizFormat {
  /// Creates a Jeopardy format playing on [board].
  const JeopardyFormat(this.board);

  static const String _type = 'jeopardy';

  /// Layout and rules of the board.
  final JeopardyBoard board;

  @override
  String get label => 'Jeopardy';

  @override
  JsonMap toJson() => {'type': _type, 'board': board.toJson()};

  @override
  List<Object?> get props => [board];
}

/// Every team bets chips on each question; a correct answer doubles them.
final class PokerFormat extends QuizFormat {
  /// Creates the poker format.
  const PokerFormat({
    this.startingChips = 100,
    this.minStake = 0,
    this.maxStake,
  });

  static const String _type = 'poker';

  /// Chips every team starts with.
  final int startingChips;

  /// Smallest stake per question (schema 12). 0 lets teams sit out; a team
  /// with fewer chips than this has to go all-in.
  final int minStake;

  /// Largest stake per question (schema 12), `null` for no limit.
  final int? maxStake;

  @override
  String get label => 'Pokerchips';

  @override
  JsonMap toJson() => {
    'type': _type,
    'startingChips': startingChips,
    'minStake': minStake,
    if (maxStake != null) 'maxStake': maxStake,
  };

  @override
  List<Object?> get props => [startingChips, minStake, maxStake];
}

/// "Biggest Snowflake": no answer is stored as correct; the rarest answer of
/// each round wins (supported from quiz schema 10 on).
///
/// Only question kinds with a finite, deterministic answer set can be played
/// (`Question.supportsUniqueness`).
final class SnowflakeFormat extends QuizFormat {
  /// Creates the format with its [scoring] rule.
  const SnowflakeFormat({this.scoring = SnowflakeScoring.winnerOnly});

  static const String _type = 'snowflake';

  /// Whether only the rarest answer scores or the points are graded.
  final SnowflakeScoring scoring;

  @override
  String get label => 'Biggest Snowflake';

  @override
  JsonMap toJson() => {'type': _type, 'scoring': scoring.name};

  @override
  List<Object?> get props => [scoring];
}

/// "Knock-out" (quiz schema 21, #102): every team starts with [lives]; a
/// wrong or missing answer costs one, the last team in the game wins. Every
/// question kind can be played; the questions keep their own points, which
/// only order teams that went out at the same time.
final class KnockoutFormat extends QuizFormat {
  /// Creates the format.
  const KnockoutFormat({this.lives = 3, this.wrongPenalty});

  @override
  final WrongPenalty? wrongPenalty;

  /// Wire tag of the format.
  static const String type = 'knockout';

  /// Lives every team starts with (1–99).
  final int lives;

  @override
  String get label => 'Knock-out';

  @override
  JsonMap toJson() => {
    'type': type,
    'lives': lives,
    if (wrongPenalty != null) 'wrongPenalty': wrongPenalty!.toJson(),
  };

  @override
  List<Object?> get props => [lives, wrongPenalty];
}

/// "Meme-Party" (quiz schema 27, #116): every player captions a random
/// template of the [sets] per round, then the group rates the memes. A meme
/// quiz has no questions; the points come only from the ratings.
final class MemeFormat extends QuizFormat {
  /// Creates the format.
  const MemeFormat({
    this.sets = const [],
    this.rounds = 5,
    this.writeSeconds = 120,
    this.voteSeconds = 20,
    this.rerolls = 30,
    this.extraTexts = 3,
    this.weights = const {},
  });

  /// Wire tag of the format.
  static const String type = 'meme';

  /// The template sets played, each in the version the quiz was saved with.
  final List<MemeSetRef> sets;

  /// Number of rounds (1–50).
  final int rounds;

  /// Time to caption a template; 0 = no limit.
  final int writeSeconds;

  /// Time to rate one meme; 0 = no limit.
  final int voteSeconds;

  /// New templates a player may draw per round (0–999).
  final int rerolls;

  /// Free text boxes a player may add to a template (0–5).
  final int extraTexts;

  /// Shares of the sets (schema 29, #164): a weight (0–[maxWeight]) for
  /// every set by id, whatever its size; 0 is never drawn. Empty: every
  /// template has the same chance, so a set counts by its size.
  final Map<String, int> weights;

  /// The highest weight of a set.
  static const maxWeight = 100;

  /// Problems of the shares [weights] for [sets]; empty when valid.
  static List<String> weightErrors(
    Iterable<MemeSetRef> sets,
    Map<String, int> weights,
  ) => [
    if (weights.isNotEmpty) ...[
      if (weights.length != sets.length ||
          sets.any((set) => !weights.containsKey(set.id)))
        'Die Anteile müssen genau die Meme-Sets der Party nennen.',
      if (weights.values.any((weight) => weight < 0 || weight > maxWeight))
        'Ein Anteil liegt zwischen 0 und 100.',
      if (weights.values.every((weight) => weight == 0))
        'Mindestens ein Meme-Set braucht einen Anteil über 0.',
    ],
  ];

  @override
  String get label => 'Meme-Party';

  /// Problems of the settings; empty when they are valid.
  List<String> get validationErrors => [
    if (sets.isEmpty) 'Eine Meme-Party braucht mindestens ein Meme-Set.',
    if (sets.map((set) => set.id).toSet().length != sets.length)
      'Ein Meme-Set ist doppelt ausgewählt.',
    if (rounds < 1 || rounds > 50) 'Eine Meme-Party hat 1 bis 50 Runden.',
    if (writeSeconds < 0 ||
        writeSeconds > 3600 ||
        voteSeconds < 0 ||
        voteSeconds > 600)
      'Ungültiges Zeitlimit der Meme-Party.',
    if (rerolls < 0 || rerolls > 999) 'Neu ziehen: 0 bis 999 Mal pro Runde.',
    if (extraTexts < 0 || extraTexts > 5)
      'Höchstens fünf eigene Zusatztexte pro Meme.',
    ...weightErrors(sets, weights),
  ];

  /// Returns a copy with selected fields replaced. Own shares follow a
  /// change of the [sets]: a new one gets an average share.
  MemeFormat copyWith({
    List<MemeSetRef>? sets,
    int? rounds,
    int? writeSeconds,
    int? voteSeconds,
    int? rerolls,
    int? extraTexts,
    Map<String, int>? weights,
  }) => MemeFormat(
    weights: _weightsFor(sets ?? this.sets, weights ?? this.weights),
    sets: sets ?? this.sets,
    rounds: rounds ?? this.rounds,
    writeSeconds: writeSeconds ?? this.writeSeconds,
    voteSeconds: voteSeconds ?? this.voteSeconds,
    rerolls: rerolls ?? this.rerolls,
    extraTexts: extraTexts ?? this.extraTexts,
  );

  static Map<String, int> _weightsFor(
    List<MemeSetRef> sets,
    Map<String, int> weights,
  ) {
    final kept = [for (final set in sets) ?weights[set.id]];
    final sum = kept.fold(0, (sum, weight) => sum + weight);
    if (sum == 0) return const {};
    return {
      for (final set in sets)
        set.id: weights[set.id] ?? (sum / kept.length).ceil(),
    };
  }

  @override
  JsonMap toJson() => {
    'type': type,
    'sets': [for (final set in sets) set.toJson()],
    'rounds': rounds,
    'writeSeconds': writeSeconds,
    'voteSeconds': voteSeconds,
    'rerolls': rerolls,
    'extraTexts': extraTexts,
    if (weights.isNotEmpty) 'weights': weights,
  };

  @override
  List<Object?> get props => [
    sets,
    rounds,
    writeSeconds,
    voteSeconds,
    rerolls,
    extraTexts,
    weights,
  ];
}
