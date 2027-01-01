/// Live bookkeeping of a Meme-Party (#116): assignments, captions, ratings
/// and results. Pictures never travel through the game: only template ids,
/// text boxes and texts. Every device renders from its own meme library,
/// or loads the one picture it shows from the host or, in an encrypted room,
/// from the server ([MemeState.streamed]).
library;

import 'dart:math' as math;

import 'package:equatable/equatable.dart';

import 'json.dart';
import 'look_style.dart';
import 'meme.dart';
import 'meme_finale.dart';
import 'meme_guess.dart';
import 'meme_reroll_bonus.dart';
import 'quiz_format.dart';

/// The id the points of Meme-Party round [round] are booked under (there is
/// no question to name).
String memeRoundScoreId(int round) => 'meme-round-$round';

/// The id the points for the right guesses of round [round] ("Wer war's?")
/// are booked under.
String memeGuessScoreId(int round) => 'meme-guess-$round';

/// The id the bonuses for drawing seldom in round [round] are booked under.
String memeRerollBonusScoreId(int round) => 'meme-bonus-$round';

/// The id the points of the finale (#245) are booked under.
const memeFinaleScoreId = 'meme-finale';

/// The round of a [memeRoundScoreId], [memeGuessScoreId] or
/// [memeRerollBonusScoreId], `null` for any other id.
int? memeRoundOfScoreId(String id) =>
    switch (RegExp(r'^meme-(?:round|guess|bonus)-([1-9][0-9]*)$')
        .firstMatch(id)) {
      final match? => int.parse(match.group(1)!),
      null => null,
    };

/// Phases of a Meme-Party round.
enum MemePhase {
  /// Before the first round.
  lobby,

  /// Players caption their template.
  writing,

  /// The memes are shown one by one and rated.
  voting,

  /// Authors, ratings and points of the round.
  roundResult,

  /// The finale (#245): the best meme of every player, one after the other.
  finaleShow,

  /// Everybody picks one favourite of the finale.
  finaleVote,

  /// The "Meme des Abends" and the votes.
  finaleResult,

  /// All rounds played.
  finished;

  static MemePhase _byName(String name) => values.firstWhere(
    (phase) => phase.name == name,
    orElse: () => throw JsonContractException('Unbekannte Meme-Phase "$name".'),
  );
}

/// A rating of a meme.
enum MemeVote {
  like,
  neutral,
  dislike;

  static MemeVote byName(String name) => values.firstWhere(
    (vote) => vote.name == name,
    orElse: () => throw JsonContractException('Unbekannte Bewertung "$name".'),
  );
}

/// What a player thinks of a template while captioning it.
enum MemeTemplateVerdict {
  good,
  bad;

  static MemeTemplateVerdict byName(String name) => values.firstWhere(
    (verdict) => verdict.name == name,
    orElse: () =>
        throw JsonContractException('Unbekannte Vorlagen-Bewertung "$name".'),
  );
}

/// Text boxes a player proposes for a template: its boxes plus the player's
/// own extra boxes, as the meme was handed in (texts are not part of it).
final class MemeBoxSuggestion extends Equatable {
  /// Creates a suggestion.
  const MemeBoxSuggestion({
    required this.imageId,
    required this.playerId,
    required this.round,
    required this.boxes,
    this.crop,
  });

  /// Restores a suggestion from [json].
  factory MemeBoxSuggestion.fromJson(JsonMap json) => MemeBoxSuggestion(
    imageId: json.readString('imageId'),
    playerId: json.readString('playerId'),
    round: json.readInt('round'),
    boxes: json.readList('boxes', MemeTextBox.fromJson),
    crop: _cropOrNull(json),
  );

  /// The boxes of [template] and the [extras] of a handed in meme on its
  /// [crop] (#214; `null`: the template's), at most the eight boxes a
  /// template may have; `null` when the player changed nothing.
  ///
  /// Boxes of the template the player removed ([removed], #140) are left
  /// out, so a suggestion may also take boxes away.
  static List<MemeTextBox>? boxesOf(
    MemeImage template,
    List<MemeExtraText> extras, {
    Set<int> removed = const {},
    MemeCrop? crop,
  }) => extras.isEmpty && removed.isEmpty && crop == null
      ? null
      : [
          for (final (index, box)
              in template.boxesIn(crop ?? template.crop).indexed)
            if (!removed.contains(index)) box,
          for (final extra in extras) extra.box,
        ].take(memeMaxBoxes).toList();

  final String imageId;

  /// Who proposed it (host only).
  final String playerId;

  /// The round it was handed in.
  final int round;

  final List<MemeTextBox> boxes;

  /// The part of the picture the [boxes] stand on; `null`: all of it.
  final MemeCrop? crop;

  /// Serializes the suggestion.
  JsonMap toJson() => {
    'imageId': imageId,
    'playerId': playerId,
    'round': round,
    'boxes': [for (final box in boxes) box.toJson()],
    'crop': ?crop?.toJson(),
  };

  @override
  List<Object?> get props => [imageId, playerId, round, boxes, crop];
}

/// Points of the ratings, set by the host (not part of the quiz).
final class MemeScoring extends Equatable {
  /// Creates the rule.
  const MemeScoring({
    this.like = 2,
    this.neutral = 1,
    this.dislike = 0,
    this.multiplier = 1,
    this.buddyLikes = 1.5,
    this.buddyMalusPercent = 10,
  });

  /// Restores the rule from [json].
  factory MemeScoring.fromJson(JsonMap json) => MemeScoring(
    like: json.readInt('like'),
    neutral: json.readInt('neutral'),
    dislike: json.readInt('dislike'),
    multiplier: readFiniteDouble(json, 'multiplier'),
    // Before 1.10.1 a buddy always counted as two likes.
    buddyLikes: json['buddyLikes'] == null
        ? 2
        : readFiniteDouble(json, 'buddyLikes'),
    buddyMalusPercent: json.readInt('buddyMalusPercent'),
  );

  /// Points per like; a Meme Buddy counts as [buddyLikes] likes.
  final int like;

  /// Points per neutral rating.
  final int neutral;

  /// Points per dislike (may be negative).
  final int dislike;

  /// Points × (1 + multiplier × approval share).
  final double multiplier;

  /// How many likes a Meme Buddy is worth (0–10, #213).
  final double buddyLikes;

  /// Share of the round points lost without giving a Meme Buddy (0–100).
  final int buddyMalusPercent;

  /// Problems of the rule; empty when it is valid.
  List<String> get validationErrors => [
    for (final value in [like, neutral, dislike])
      if (value.abs() > 1000) 'Punkte pro Bewertung: −1000 bis 1000.',
    if (!multiplier.isFinite || multiplier < 0 || multiplier > 100)
      'Der Multiplikator liegt zwischen 0 und 100.',
    if (!buddyLikes.isFinite || buddyLikes < 0 || buddyLikes > 10)
      'Ein Meme Buddy zählt 0 bis 10 Likes.',
    if (buddyMalusPercent < 0 || buddyMalusPercent > 100)
      'Der Buddy-Abzug liegt zwischen 0 und 100 %.',
  ];

  /// Serializes the rule.
  JsonMap toJson() => {
    'like': like,
    'neutral': neutral,
    'dislike': dislike,
    'multiplier': multiplier,
    'buddyLikes': buddyLikes,
    'buddyMalusPercent': buddyMalusPercent,
  };

  @override
  List<Object?> get props => [
    like,
    neutral,
    dislike,
    multiplier,
    buddyLikes,
    buddyMalusPercent,
  ];
}

/// A free text a player put onto the template.
final class MemeExtraText extends Equatable {
  /// Creates an extra text.
  const MemeExtraText({required this.box, required this.text});

  /// Restores an extra text from [json].
  factory MemeExtraText.fromJson(JsonMap json) => MemeExtraText(
    box: MemeTextBox.fromJson(json.readObject('box')),
    text: json.readString('text'),
  );

  /// Where it stands; `whiteBackground` is the player's choice.
  final MemeTextBox box;

  final String text;

  /// Serializes the text.
  JsonMap toJson() => {'box': box.toJson(), 'text': text};

  @override
  List<Object?> get props => [box, text];
}

/// Longest text of one box.
const memeTextMaxLength = 200;

/// A captioned template of one player.
final class MemeEntry extends Equatable {
  /// Creates an entry.
  const MemeEntry({
    required this.imageId,
    this.texts = const [],
    this.extras = const [],
    this.removedBoxes = const {},
    this.crop,
    this.authorId,
  });

  /// Restores an entry from [json].
  factory MemeEntry.fromJson(JsonMap json) => MemeEntry(
    imageId: json.readString('imageId'),
    texts: json.readStringList('texts'),
    extras: json['extras'] == null
        ? const []
        : json.readList('extras', MemeExtraText.fromJson),
    removedBoxes: json['removedBoxes'] == null
        ? const {}
        : {
            for (final index in json['removedBoxes'] as List<Object?>)
              index as int,
          },
    crop: _cropOrNull(json),
    authorId: json.readStringOrNull('authorId'),
  );

  /// The template.
  final String imageId;

  /// One text per box of the template (empty = its default text).
  final List<String> texts;

  /// Free texts of the player.
  final List<MemeExtraText> extras;

  /// Boxes of the template (by index) the player removed from this meme
  /// (#140); they show nothing, not even their default text.
  final Set<int> removedBoxes;

  /// The part of the picture the player shows (#214), [MemeCrop.full] for
  /// all of it; `null`: as the template. The [extras] stand on that part.
  final MemeCrop? crop;

  /// Whether the player changed nothing on the template.
  bool get isUntouched =>
      texts.every((text) => text.trim().isEmpty) &&
      extras.isEmpty &&
      removedBoxes.isEmpty &&
      crop == null;

  /// The part of [template] to draw, `null` for the whole picture.
  MemeCrop? cropOn(MemeImage? template) {
    final shown = crop ?? template?.crop;
    return shown == null || shown.isFull ? null : shown;
  }

  /// The author; withheld from guests until the round result.
  final String? authorId;

  /// Problems of the entry for a template with [boxCount] boxes that allows
  /// [maxExtras] extra texts; empty when it is valid.
  List<String> problems(int boxCount, int maxExtras) => [
    if (texts.length > boxCount) 'Zu viele Texte für diese Vorlage.',
    if (removedBoxes.any((index) => index < 0 || index >= boxCount))
      'Dieses Textfeld gibt es nicht.',
    if (extras.length > maxExtras) 'Zu viele Zusatztexte.',
    for (final text in [...texts, for (final extra in extras) extra.text])
      if (text.length > memeTextMaxLength) 'Ein Text ist zu lang.',
    ?crop?.problem,
  ];

  /// Returns a copy with the author set or removed.
  MemeEntry withAuthor(String? authorId) => MemeEntry(
    imageId: imageId,
    texts: texts,
    extras: extras,
    removedBoxes: removedBoxes,
    crop: crop,
    authorId: authorId,
  );

  /// Returns a copy with another crop.
  MemeEntry withCrop(MemeCrop? crop) => MemeEntry(
    imageId: imageId,
    texts: texts,
    extras: extras,
    removedBoxes: removedBoxes,
    crop: crop,
    authorId: authorId,
  );

  /// Serializes the entry.
  JsonMap toJson() => {
    'imageId': imageId,
    'texts': texts,
    if (extras.isNotEmpty) 'extras': [for (final e in extras) e.toJson()],
    if (removedBoxes.isNotEmpty)
      'removedBoxes': (removedBoxes.toList()..sort()),
    'crop': ?crop?.toJson(),
    if (authorId != null) 'authorId': authorId,
  };

  @override
  List<Object?> get props => [
    imageId,
    texts,
    extras,
    removedBoxes,
    crop,
    authorId,
  ];
}

MemeCrop? _cropOrNull(JsonMap json) => switch (json.readObjectOrNull('crop')) {
  final JsonMap value => MemeCrop.fromJson(value),
  null => null,
};

/// What is drawn of [entry]: the part of the picture (`null`: all of it) and
/// the template's boxes on it. [boxes] are the ones a result was rated with,
/// which already stand on the crop of its entry.
({MemeCrop? crop, List<MemeTextBox> boxes}) memeEntryLayout(
  MemeEntry entry,
  MemeImage? template, {
  List<MemeTextBox> boxes = const [],
}) {
  if (boxes.isNotEmpty) return (crop: entry.cropOn(null), boxes: boxes);
  final crop = entry.cropOn(template);
  return (crop: crop, boxes: template?.boxesIn(crop) ?? MemeTextBox.classic);
}

/// The texts a finished meme shows, in drawing order (#140): the boxes of
/// the template that were not [removed] with their text (or default text),
/// then the [extras]. A box without any text is left out, so an empty box
/// never shows as a blank (white) patch.
List<(MemeTextBox, String)> memeShownTexts(
  List<MemeTextBox> boxes,
  List<String> texts,
  List<MemeExtraText> extras, {
  Set<int> removed = const {},
}) => [
  for (final (index, box) in boxes.indexed)
    if (!removed.contains(index))
      if (index < texts.length && texts[index].trim().isNotEmpty
              ? texts[index]
              : box.defaultText
          case final text when text.trim().isNotEmpty)
        (box, text),
  for (final extra in extras)
    if (extra.text.trim().isNotEmpty) (extra.box, extra.text),
];

/// The place of [result] among the [results] of its round: equal points
/// share one, like in every other ranking.
int memeResultPlace(List<MemeResult> results, MemeResult result) =>
    1 + results.where((other) => other.points > result.points).length;

/// The ratings of one meme and what its author got.
final class MemeResult extends Equatable {
  /// Creates a result.
  const MemeResult({
    required this.authorId,
    required this.entry,
    this.likes = 0,
    this.neutrals = 0,
    this.dislikes = 0,
    this.buddies = 0,
    this.points = 0,
    this.ratedShare = 1,
    this.gaveBuddy = true,
    this.boxes = const [],
    this.guess,
    this.rerollBonus,
  });

  /// Restores a result from [json].
  factory MemeResult.fromJson(JsonMap json) => MemeResult(
    authorId: json.readString('authorId'),
    entry: MemeEntry.fromJson(json.readObject('entry')),
    likes: json.readInt('likes'),
    neutrals: json.readInt('neutrals'),
    dislikes: json.readInt('dislikes'),
    buddies: json.readInt('buddies'),
    points: json.readInt('points'),
    ratedShare: readFiniteDouble(json, 'ratedShare'),
    gaveBuddy: json.readBool('gaveBuddy'),
    boxes: json['boxes'] == null
        ? const []
        : json.readList('boxes', MemeTextBox.fromJson),
    guess: switch (json.readObjectOrNull('guess')) {
      final JsonMap guess => MemeGuessResult.fromJson(guess),
      null => null,
    },
    rerollBonus: switch (json.readObjectOrNull('rerollBonus')) {
      final JsonMap bonus => MemeRerollBonus.fromJson(bonus),
      null => null,
    },
  );

  final String authorId;
  final MemeEntry entry;
  final int likes;
  final int neutrals;
  final int dislikes;

  /// Meme Buddies the meme received.
  final int buddies;

  /// Points the author got for the round.
  final int points;

  /// Share of the other memes the author rated (0–1).
  final double ratedShare;

  /// Whether the author gave a Meme Buddy this round.
  final bool gaveBuddy;

  /// The template's boxes (on the crop of the [entry]) when the meme was
  /// rated, so a later change of the template never moves its texts; empty in older game saves (the
  /// template's current boxes are used then).
  final List<MemeTextBox> boxes;

  /// Who knew the author ("Wer war's?"); `null` in a round without guesses.
  final MemeGuessResult? guess;

  /// What the author got on top of the [points] for drawing seldom; `null`
  /// for nothing.
  final MemeRerollBonus? rerollBonus;

  /// The same result after the host merged player [source] into [target].
  MemeResult withPlayerMerged(String source, String target) {
    final author = authorId == source ? target : authorId;
    return MemeResult(
      authorId: author,
      entry: author == authorId ? entry : entry.withAuthor(author),
      likes: likes,
      neutrals: neutrals,
      dislikes: dislikes,
      buddies: buddies,
      points: points,
      ratedShare: ratedShare,
      gaveBuddy: gaveBuddy,
      boxes: boxes,
      guess: guess?.withPlayerMerged(source, target, author: author),
      rerollBonus: rerollBonus,
    );
  }

  /// The same meme with [points] instead: the votes of the finale.
  MemeResult withPoints(int points) => MemeResult(
    authorId: authorId,
    entry: entry,
    likes: likes,
    neutrals: neutrals,
    dislikes: dislikes,
    buddies: buddies,
    points: points,
    ratedShare: ratedShare,
    gaveBuddy: gaveBuddy,
    boxes: boxes,
    guess: guess,
    rerollBonus: rerollBonus,
  );

  /// Serializes the result.
  JsonMap toJson() => {
    'authorId': authorId,
    'entry': entry.toJson(),
    'likes': likes,
    'neutrals': neutrals,
    'dislikes': dislikes,
    'buddies': buddies,
    'points': points,
    'ratedShare': ratedShare,
    'gaveBuddy': gaveBuddy,
    if (boxes.isNotEmpty) 'boxes': [for (final box in boxes) box.toJson()],
    'guess': ?guess?.toJson(),
    'rerollBonus': ?rerollBonus?.toJson(),
  };

  @override
  List<Object?> get props => [
    authorId,
    entry,
    likes,
    neutrals,
    dislikes,
    buddies,
    points,
    ratedShare,
    gaveBuddy,
    boxes,
    guess,
    rerollBonus,
  ];
}

/// How long a meme stays on stage after everybody rated it or its time ran
/// out (#136, #137): the last ratings show, late ones still count.
const Duration memeVotePause = Duration(seconds: 4);

/// The state of a Meme-Party.
///
/// Public to guests through [forGuests] / [personalizedFor]: a player sees
/// the own template and texts, the memes already shown in the vote without
/// authors, the own ratings, and everything once the round result is shown.
final class MemeState extends Equatable {
  /// Creates the state.
  const MemeState({
    required this.sets,
    required this.templates,
    this.rounds = 5,
    this.writeSeconds = 120,
    this.voteSeconds = 20,
    this.rerolls = 30,
    this.extraTexts = 3,
    this.scoring = const MemeScoring(),
    this.noTimeLimits = false,
    this.style = LookStyle.standard,
    this.shuffleStyle = false,
    this.phase = MemePhase.lobby,
    this.round = 0,
    this.assignments = const {},
    this.rerollsUsed = const {},
    this.entries = const {},
    this.votingOrder = const [],
    this.votingIndex = 0,
    this.votes = const {},
    this.buddies = const {},
    this.deadlineMicros,
    this.usedCounts = const {},
    this.rerolledCounts = const {},
    this.handedInCounts = const {},
    this.shownCounts = const {},
    this.results = const [],
    this.history = const [],
    this.missingSets = const {},
    this.ownMemeOnStage = false,
    this.templateVerdicts = const {},
    this.boxSuggestions = const [],
    this.serverSetIds = const {},
    this.votingLateness = const {},
    this.manualVoting = false,
    this.votesCompleteAtMicros,
    this.phaseStartedAtMicros,
    this.extraTextsThisRound,
    this.downloadLinks = const {},
    this.setSizes = const {},
    this.weights = const {},
    this.quizWeights = const {},
    this.streamed = false,
    this.upcoming = const {},
    this.rerollQueue = const {},
    this.prefetch = const [],
    this.playsFinale = false,
    this.finalePoints = 0,
    this.finale,
    this.playsGuess = false,
    this.guessPoints = MemeGuessResult.defaultPoints,
    this.guesses = const {},
    this.playsRerollBonus = false,
    this.rerollBonusPoints = MemeRerollBonus.defaultPoints,
  });

  /// Restores the state from [json].
  factory MemeState.fromJson(JsonMap json) => MemeState(
    sets: json.readList('sets', MemeSetRef.fromJson),
    templates: {
      for (final image in json.readList('templates', MemeImage.fromJson))
        image.id: image,
    },
    rounds: json.readInt('rounds'),
    writeSeconds: json.readInt('writeSeconds'),
    voteSeconds: json.readInt('voteSeconds'),
    rerolls: json.readInt('rerolls'),
    extraTexts: json.readInt('extraTexts'),
    scoring: MemeScoring.fromJson(json.readObject('scoring')),
    noTimeLimits: json.readBool('noTimeLimits'),
    style: LookStyle.byName(json['style']),
    shuffleStyle: json.readBool('shuffleStyle', orElse: false),
    phase: MemePhase._byName(json.readString('phase')),
    round: json.readInt('round'),
    assignments: _readMap(json, 'assignments', (value) => value as String),
    rerollsUsed: _readMap(json, 'rerollsUsed', (value) => value as int),
    entries: _readMap(
      json,
      'entries',
      (value) => MemeEntry.fromJson(value as JsonMap),
    ),
    votingOrder: json.readStringList('votingOrder'),
    votingIndex: json.readInt('votingIndex'),
    votes: _readMap(
      json,
      'votes',
      (value) => {
        for (final entry in (value as JsonMap).entries)
          entry.key: MemeVote.byName(entry.value as String),
      },
    ),
    buddies: _readMap(json, 'buddies', (value) => value as String),
    deadlineMicros: json.readIntOrNull('deadlineMicros'),
    usedCounts: _readMap(json, 'usedCounts', (value) => value as int),
    rerolledCounts: _readCounts(json, 'rerolledCounts'),
    handedInCounts: _readCounts(json, 'handedInCounts'),
    shownCounts: _readMap(
      json,
      'shownCounts',
      (value) => {
        for (final entry in (value as JsonMap).entries)
          entry.key: entry.value as int,
      },
    ),
    results: json.readList('results', MemeResult.fromJson),
    history: json['history'] == null
        ? const []
        : [
            for (final round in json['history'] as List<Object?>)
              [
                for (final result in round as List<Object?>)
                  MemeResult.fromJson(result as JsonMap),
              ],
          ],
    missingSets: _readMap(
      json,
      'missingSets',
      (value) => [for (final id in value as List<Object?>) id as String],
    ),
    ownMemeOnStage: json.readBool('ownMemeOnStage'),
    manualVoting: json.readBool('manualVoting', orElse: false),
    votesCompleteAtMicros: json.readIntOrNull('votesCompleteAtMicros'),
    phaseStartedAtMicros: json.readIntOrNull('phaseStartedAtMicros'),
    extraTextsThisRound: json.readIntOrNull('extraTextsThisRound'),
    downloadLinks: json['downloadLinks'] == null
        ? const {}
        : _readMap(json, 'downloadLinks', (value) => value as String),
    setSizes: _readCounts(json, 'setSizes'),
    weights: _readCounts(json, 'weights'),
    quizWeights: _readCounts(json, 'quizWeights'),
    votingLateness: json['votingLateness'] == null
        ? const {}
        : _readMap(
            json,
            'votingLateness',
            (value) => (value as num).toDouble(),
          ),
    templateVerdicts: _readMap(
      json,
      'templateVerdicts',
      (value) => {
        for (final entry in (value as JsonMap).entries)
          entry.key: MemeTemplateVerdict.byName(entry.value as String),
      },
    ),
    boxSuggestions: json['boxSuggestions'] == null
        ? const []
        : json.readList('boxSuggestions', MemeBoxSuggestion.fromJson),
    serverSetIds: json['serverSets'] == null
        ? const {}
        : json.readStringList('serverSets').toSet(),
    streamed: json.readBool('streamed', orElse: false),
    upcoming: _readMap(
      json,
      'upcoming',
      (value) => [for (final id in value as List<Object?>) id as String],
    ),
    rerollQueue: _readMap(
      json,
      'rerollQueue',
      (value) => [for (final id in value as List<Object?>) id as String],
    ),
    prefetch: json['prefetch'] == null
        ? const []
        : json.readStringList('prefetch'),
    playsFinale: json.readBool('playsFinale', orElse: false),
    finalePoints: json.readIntOrNull('finalePoints') ?? 0,
    finale: switch (json.readObjectOrNull('finale')) {
      final JsonMap finale => MemeFinale.fromJson(finale),
      null => null,
    },
    playsGuess: json.readBool('playsGuess', orElse: false),
    guessPoints:
        json.readIntOrNull('guessPoints') ?? MemeGuessResult.defaultPoints,
    guesses: _readMap(
      json,
      'guesses',
      (value) => {
        for (final guess in (value as JsonMap).entries)
          guess.key: guess.value as String,
      },
    ),
    playsRerollBonus: json.readBool('playsRerollBonus', orElse: false),
    rerollBonusPoints:
        json.readIntOrNull('rerollBonusPoints') ??
        MemeRerollBonus.defaultPoints,
  );

  /// The sets played (id and version).
  final List<MemeSetRef> sets;

  /// Ids of the [sets] the host plays from its server instead of from its
  /// own library (#228).
  ///
  /// A runtime fact, not part of the quiz: a quiz stores plain
  /// [MemeSetRef]s (no schema change), and the host decides when hosting
  /// by looking the references up in the server's catalog. Host-only: for a
  /// guest it is a set like any other, whose pictures come from the host
  /// while it sends them ([streamed]).
  final Set<String> serverSetIds;

  static Map<String, int> _readCounts(JsonMap json, String key) =>
      json[key] == null
      ? const {}
      : _readMap(json, key, (value) => value as int);

  /// How many templates every set brought (a template in several sets counts
  /// for the first one), in the order of [sets]: [templates] holds them set
  /// by set in this order. Host only; empty in older game saves.
  final Map<String, int> setSizes;

  /// Shares of the sets in this session (#164, host only), see
  /// [MemeFormat.weights]; empty: by size.
  final Map<String, int> weights;

  /// The shares the quiz brought, to go back to (host only).
  final Map<String, int> quizWeights;

  /// Whether the LAN host sends the pictures to devices without the sets
  /// (experimental, #211): then every player is dealt in, and each one is
  /// told which pictures to load ahead ([prefetch]). Public.
  final bool streamed;

  /// Host only, while [streamed]: per player the templates of the next round,
  /// its template first and then the candidates for its rerolls, drawn ahead
  /// so the device can load them before the round starts.
  final Map<String, List<String>> upcoming;

  /// Host only, while [streamed]: per player the remaining reroll candidates
  /// of the round on stage, taken in order.
  final Map<String, List<String>> rerollQueue;

  /// In a player's own view while [streamed]: the templates the device should
  /// load now, most urgent first (see [personalizedFor]).
  final List<String> prefetch;

  /// How many candidates are kept ahead of a player.
  static const prefetchAhead = 3;

  /// The templates [playerId] should hold next, most urgent first: in the
  /// vote the next memes on stage, otherwise the own template and the next
  /// reroll candidates, then those of the next round.
  List<String> prefetchFor(String playerId) {
    if (!streamed) return const [];
    final ids = <String>[];
    void add(String? id) {
      if (id != null && id.isNotEmpty && !ids.contains(id)) ids.add(id);
    }

    if (phase == MemePhase.writing) {
      add(assignments[playerId]);
      (rerollQueue[playerId] ?? const []).take(prefetchAhead).forEach(add);
    }
    if (phase == MemePhase.voting) {
      for (
        var i = votingIndex;
        i < votingOrder.length && i <= votingIndex + prefetchAhead;
        i++
      ) {
        add(entries[votingOrder[i]]?.imageId);
      }
    }
    if (phase == MemePhase.finaleShow) {
      finaleMemes
          .skip(finale!.step)
          .take(prefetchAhead + 1)
          .forEach((result) => add(result.entry.imageId));
    }
    if (phase != MemePhase.writing && phase != MemePhase.finished) {
      (upcoming[playerId] ?? const []).take(prefetchAhead + 1).forEach(add);
    }
    return ids;
  }

  /// Whether [playerId] may fetch the template [id] from the host now: the
  /// templates of its own view and every template already played in this
  /// party (results, end gallery, saving a meme).
  bool mayStream(String playerId, String id) {
    if (!streamed || id.isEmpty) return false;
    if (personalizedFor(playerId).templates.containsKey(id)) return true;
    return history.any(
      (round) => round.any((result) => result.entry.imageId == id),
    );
  }

  /// Whether a TV in the LAN may fetch the template [id] from the host now
  /// (#192): the meme on stage, the results and the rounds played, never a
  /// template somebody still captions.
  bool mayShowOnTv(String id) =>
      id.isNotEmpty &&
      (forGuests().templates.containsKey(id) ||
          history.any(
            (round) => round.any((result) => result.entry.imageId == id),
          ));

  /// The templates of every set with its weight, or `null` when every
  /// template has the same chance.
  List<({List<String> pool, int weight})>? get weightedPools {
    if (weights.isEmpty || setSizes.isEmpty) return null;
    final ids = templates.keys.toList();
    final pools = <({List<String> pool, int weight})>[];
    var start = 0;
    for (final MapEntry(key: id, value: size) in setSizes.entries) {
      final end = (start + size).clamp(0, ids.length);
      pools.add((pool: ids.sublist(start, end), weight: weights[id] ?? 0));
      start = end;
    }
    return pools;
  }

  /// Host setting of this session (#161): where players get the ZIP of a
  /// set, by set id; [allSetsLink] is the link for all sets together. Public,
  /// never part of the quiz.
  final Map<String, String> downloadLinks;

  /// The key of the link for all sets in [downloadLinks].
  static const allSetsLink = '';

  /// Whether the host plays any set from its server.
  bool get usesServerSets => serverSetIds.isNotEmpty;

  /// The sets the host has in its own library and could hand on.
  List<MemeSetRef> get localSets => [
    for (final ref in sets)
      if (!serverSetIds.contains(ref.id)) ref,
  ];

  /// The playable templates without bytes (ids and boxes), host side all of
  /// them; guests get only the ones they need right now.
  final Map<String, MemeImage> templates;

  final int rounds;
  final int writeSeconds;
  final int voteSeconds;
  final int rerolls;
  final int extraTexts;

  /// Points of the ratings (host setting).
  final MemeScoring scoring;

  /// Host setting: no time limits, the game waits for everybody.
  final bool noTimeLimits;

  /// Host setting: the look of the party on every device.
  final LookStyle style;

  /// Whether every round starts in another style, picked at random.
  final bool shuffleStyle;

  final MemePhase phase;

  /// Current round, 1-based (0 before the first).
  final int round;

  /// Template of each player this round.
  final Map<String, String> assignments;

  /// Rerolls each player used this round.
  final Map<String, int> rerollsUsed;

  /// Handed in memes of this round by player.
  final Map<String, MemeEntry> entries;

  /// Authors in the order their memes are shown.
  final List<String> votingOrder;

  /// Host setting "Bewerten ohne Zeitlimit" (#135): the vote has no clock
  /// and does not move on by itself when everybody rated; the host (or the
  /// autopilot) moves on.
  final bool manualVoting;

  /// When the meme on stage was rated by everybody, or its time ran out
  /// (#136, #137): the vote then stays open for [memeVotePause] so the last
  /// ratings show, and late ratings still count. `null` while the vote
  /// waits for ratings.
  final int? votesCompleteAtMicros;

  /// Whether the meme on stage waits only for its short pause.
  bool get votesComplete => votesCompleteAtMicros != null;

  /// When the phase (or the meme on stage) started, for the autopilot.
  final int? phaseStartedAtMicros;

  /// Host-only: how late every author stood in the votes of this game so
  /// far (sum of `memeVotingLateness`), so the next order balances it out
  /// (#139). Never sent to guests.
  final Map<String, double> votingLateness;

  /// The meme on stage in the vote ([votingOrder] index).
  final int votingIndex;

  /// Ratings: author → voter → rating.
  final Map<String, Map<String, MemeVote>> votes;

  /// Meme Buddies of this round: voter → author.
  final Map<String, String> buddies;

  /// When the current phase (writing, rating one meme) ends on the host
  /// clock; `null` without a limit.
  final int? deadlineMicros;

  /// How often each template was handed in this game, empty ones of a round
  /// that ran out included (host only, for the draw).
  final Map<String, int> usedCounts;

  /// How often a player drew another template instead of each one, and how
  /// many memes somebody really made with it (#220): for the library, over a
  /// restart of the party, never sent to guests.
  final Map<String, int> rerolledCounts;
  final Map<String, int> handedInCounts;

  /// How often each template was shown to each player: player → template →
  /// count (host only).
  final Map<String, Map<String, int>> shownCounts;

  /// Results of the last finished round.
  final List<MemeResult> results;

  /// Results of all finished rounds (protocol).
  final List<List<MemeResult>> history;

  /// Host setting (#245): after the last round the best meme of every player
  /// meets in a finale.
  final bool playsFinale;

  /// Host setting: points for the "Meme des Abends"; 0 for the title alone.
  final int finalePoints;

  /// The finale on stage or played, `null` before it.
  final MemeFinale? finale;

  /// Whether the finale is on stage: its show, its vote or its result.
  bool get inFinale => switch (phase) {
    MemePhase.finaleShow ||
    MemePhase.finaleVote ||
    MemePhase.finaleResult => true,
    _ => false,
  };

  /// The memes of the [finale] in the order they are shown.
  List<MemeResult> get finaleMemes => [
    for (final meme in finale?.memes ?? const <MemeFinalist>[])
      ?_finalist(meme),
  ];

  MemeResult? _finalist(MemeFinalist meme) {
    if (meme.round < 1 || meme.round > history.length) return null;
    for (final result in history[meme.round - 1]) {
      if (result.authorId == meme.authorId) return result;
    }
    return null;
  }

  /// The meme of the finale on stage before the vote.
  MemeResult? get finaleMemeOnStage => phase == MemePhase.finaleShow
      ? finaleMemes.elementAtOrNull(finale?.step ?? 0)
      : null;

  /// How the finale ended: its memes with their votes as points, best first;
  /// empty before.
  List<MemeResult> get finaleResults {
    final tally = finale?.tally;
    if (tally == null) return const [];
    return [
      for (final result in finaleMemes)
        result.withPoints(tally[result.authorId] ?? 0),
    ]..sort((a, b) => b.points.compareTo(a.points));
  }

  /// Seconds to pick a favourite of the finale; 0 = none. There are several
  /// memes to look at again, so it is longer than rating one.
  int get finaleVoteSeconds =>
      voteSeconds == 0 ? 0 : math.max(30, 2 * voteSeconds);

  /// Host setting "Wer war's?": while a meme is rated, everybody guesses who
  /// made it.
  final bool playsGuess;

  /// Host setting: points for every right guess; 0 to guess just for fun.
  final int guessPoints;

  /// Who takes whom for the author of a meme: author → voter → guess, empty
  /// for "no idea". Guests see that somebody guessed and only the own guess.
  final Map<String, Map<String, String>> guesses;

  /// Whether the authors of the vote on stage are guessed: with fewer memes
  /// there is nothing to guess.
  bool get guessesAuthors =>
      playsGuess && votingOrder.length >= MemeGuessResult.minMemes;

  /// Whether the host may change the guessing now: not in the middle of a
  /// vote, and not when no round follows.
  bool get mayChangeGuess => switch (phase) {
    MemePhase.lobby || MemePhase.writing || MemePhase.roundResult => true,
    MemePhase.voting ||
    MemePhase.finaleShow ||
    MemePhase.finaleVote ||
    MemePhase.finaleResult ||
    MemePhase.finished => false,
  };

  /// Host setting: whoever draws seldom gets a bonus ([rerollBonusOf]).
  final bool playsRerollBonus;

  /// Host setting: points for staying with the first template.
  final int rerollBonusPoints;

  /// The bonus [playerId] still gets for staying with the template of this
  /// round, once somebody likes the meme. Where nobody can draw again there
  /// is nothing to reward.
  int rerollBonusOf(String playerId) => playsRerollBonus && rerolls > 0
      ? MemeRerollBonus.pointsFor(
          rerollsUsed[playerId] ?? 0,
          full: rerollBonusPoints,
        )
      : 0;

  /// Whether the host may change the bonus now: only between two rounds, so
  /// nobody drew under other rules.
  bool get mayChangeRerollBonus =>
      phase == MemePhase.lobby || phase == MemePhase.roundResult;

  /// Whether [playerId] is done with the meme on stage: rated, and guessed
  /// where the authors are guessed.
  bool doneWithStage(String playerId) {
    final author = currentAuthorId;
    return playerId == author ||
        ((votes[author]?.containsKey(playerId) ?? false) &&
            (!guessesAuthors ||
                (guesses[author]?.containsKey(playerId) ?? false)));
  }

  /// Players whose device lacks sets: player → missing set ids.
  final Map<String, List<String>> missingSets;

  /// In a player's personal view: the meme on stage is the player's own
  /// (nobody rates the own meme).
  final bool ownMemeOnStage;

  /// What the players think of the templates: template → player → verdict
  /// (host only; a player sees the own verdict on the own template).
  final Map<String, Map<String, MemeTemplateVerdict>> templateVerdicts;

  /// Text boxes players proposed with their extra texts (host only).
  final List<MemeBoxSuggestion> boxSuggestions;

  /// How many players found [imageId] good and bad.
  ({int good, int bad}) verdictsOf(String imageId) {
    final verdicts = templateVerdicts[imageId]?.values ?? const [];
    return (
      good: verdicts.where((v) => v == MemeTemplateVerdict.good).length,
      bad: verdicts.where((v) => v == MemeTemplateVerdict.bad).length,
    );
  }

  /// The box suggestions for [imageId], oldest first.
  List<MemeBoxSuggestion> suggestionsFor(String imageId) => [
    for (final suggestion in boxSuggestions)
      if (suggestion.imageId == imageId) suggestion,
  ];

  /// The most extra texts any limit of this round allowed (#160): a host who
  /// lowers [extraTexts] while players caption keeps the texts they already
  /// added; `null` when the limit was not lowered this round.
  final int? extraTextsThisRound;

  /// Extra texts a meme handed in this round may carry.
  int get allowedExtraTexts => extraTextsThisRound == null
      ? extraTexts
      : (extraTextsThisRound! > extraTexts ? extraTextsThisRound! : extraTexts);

  /// Time limit of the current phase in seconds; 0 = none. While a rated
  /// meme waits for its pause, the length of the pause.
  int get phaseSeconds => switch (phase) {
    MemePhase.voting || MemePhase.finaleVote when votesComplete =>
      manualVoting ? 0 : memeVotePause.inSeconds,
    // Nobody has to do anything while the memes of the finale pass by, so
    // they pass without time limits too.
    MemePhase.finaleShow =>
      manualVoting ? 0 : MemeFinale.showSeconds(finale?.memes.length ?? 0),
    _ when noTimeLimits => 0,
    MemePhase.writing => writeSeconds,
    MemePhase.voting => manualVoting ? 0 : voteSeconds,
    MemePhase.finaleVote => manualVoting ? 0 : finaleVoteSeconds,
    MemePhase.lobby ||
    MemePhase.roundResult ||
    MemePhase.finaleResult ||
    MemePhase.finished => 0,
  };

  /// The author whose meme is rated right now.
  String? get currentAuthorId =>
      phase == MemePhase.voting && votingIndex < votingOrder.length
      ? votingOrder[votingIndex]
      : null;

  /// The meme rated right now, without its author.
  MemeEntry? get currentEntry => switch (currentAuthorId) {
    final author? => entries[author]?.withAuthor(null),
    null => null,
  };

  /// Whether [playerId] may still draw a new template this round.
  bool canReroll(String playerId) =>
      phase == MemePhase.writing &&
      !entries.containsKey(playerId) &&
      (rerollsUsed[playerId] ?? 0) < rerolls;

  /// Returns a copy with selected fields replaced.
  MemeState copyWith({
    List<MemeSetRef>? sets,
    Map<String, MemeImage>? templates,
    int? rounds,
    int? writeSeconds,
    int? voteSeconds,
    int? rerolls,
    int? extraTexts,
    Object? extraTextsThisRound = _unset,
    MemeScoring? scoring,
    bool? noTimeLimits,
    LookStyle? style,
    bool? shuffleStyle,
    MemePhase? phase,
    int? round,
    Map<String, String>? assignments,
    Map<String, int>? rerollsUsed,
    Map<String, MemeEntry>? entries,
    List<String>? votingOrder,
    int? votingIndex,
    Map<String, Map<String, MemeVote>>? votes,
    Map<String, String>? buddies,
    Object? deadlineMicros = _unset,
    Map<String, int>? usedCounts,
    Map<String, int>? rerolledCounts,
    Map<String, int>? handedInCounts,
    Map<String, Map<String, int>>? shownCounts,
    List<MemeResult>? results,
    List<List<MemeResult>>? history,
    Map<String, List<String>>? missingSets,
    bool? ownMemeOnStage,
    Map<String, Map<String, MemeTemplateVerdict>>? templateVerdicts,
    List<MemeBoxSuggestion>? boxSuggestions,
    Set<String>? serverSetIds,
    Map<String, double>? votingLateness,
    bool? manualVoting,
    Object? votesCompleteAtMicros = _unset,
    Object? phaseStartedAtMicros = _unset,
    Map<String, String>? downloadLinks,
    Map<String, int>? weights,
    bool? streamed,
    Map<String, List<String>>? upcoming,
    Map<String, List<String>>? rerollQueue,
    List<String>? prefetch,
    bool? playsFinale,
    int? finalePoints,
    Object? finale = _unset,
    bool? playsGuess,
    int? guessPoints,
    Map<String, Map<String, String>>? guesses,
    bool? playsRerollBonus,
    int? rerollBonusPoints,
  }) => MemeState(
    playsRerollBonus: playsRerollBonus ?? this.playsRerollBonus,
    rerollBonusPoints: rerollBonusPoints ?? this.rerollBonusPoints,
    playsGuess: playsGuess ?? this.playsGuess,
    guessPoints: guessPoints ?? this.guessPoints,
    guesses: guesses ?? this.guesses,
    playsFinale: playsFinale ?? this.playsFinale,
    finalePoints: finalePoints ?? this.finalePoints,
    finale: identical(finale, _unset) ? this.finale : finale as MemeFinale?,
    streamed: streamed ?? this.streamed,
    upcoming: upcoming ?? this.upcoming,
    rerollQueue: rerollQueue ?? this.rerollQueue,
    prefetch: prefetch ?? this.prefetch,
    setSizes: setSizes,
    quizWeights: quizWeights,
    weights: weights ?? this.weights,
    downloadLinks: downloadLinks ?? this.downloadLinks,
    votingLateness: votingLateness ?? this.votingLateness,
    manualVoting: manualVoting ?? this.manualVoting,
    votesCompleteAtMicros: identical(votesCompleteAtMicros, _unset)
        ? this.votesCompleteAtMicros
        : votesCompleteAtMicros as int?,
    phaseStartedAtMicros: identical(phaseStartedAtMicros, _unset)
        ? this.phaseStartedAtMicros
        : phaseStartedAtMicros as int?,
    serverSetIds: serverSetIds ?? this.serverSetIds,
    sets: sets ?? this.sets,
    templates: templates ?? this.templates,
    rounds: rounds ?? this.rounds,
    writeSeconds: writeSeconds ?? this.writeSeconds,
    voteSeconds: voteSeconds ?? this.voteSeconds,
    rerolls: rerolls ?? this.rerolls,
    extraTexts: extraTexts ?? this.extraTexts,
    extraTextsThisRound: identical(extraTextsThisRound, _unset)
        ? this.extraTextsThisRound
        : extraTextsThisRound as int?,
    scoring: scoring ?? this.scoring,
    noTimeLimits: noTimeLimits ?? this.noTimeLimits,
    style: style ?? this.style,
    shuffleStyle: shuffleStyle ?? this.shuffleStyle,
    phase: phase ?? this.phase,
    round: round ?? this.round,
    assignments: assignments ?? this.assignments,
    rerollsUsed: rerollsUsed ?? this.rerollsUsed,
    entries: entries ?? this.entries,
    votingOrder: votingOrder ?? this.votingOrder,
    votingIndex: votingIndex ?? this.votingIndex,
    votes: votes ?? this.votes,
    buddies: buddies ?? this.buddies,
    deadlineMicros: identical(deadlineMicros, _unset)
        ? this.deadlineMicros
        : deadlineMicros as int?,
    usedCounts: usedCounts ?? this.usedCounts,
    rerolledCounts: rerolledCounts ?? this.rerolledCounts,
    handedInCounts: handedInCounts ?? this.handedInCounts,
    shownCounts: shownCounts ?? this.shownCounts,
    results: results ?? this.results,
    history: history ?? this.history,
    missingSets: missingSets ?? this.missingSets,
    ownMemeOnStage: ownMemeOnStage ?? this.ownMemeOnStage,
    templateVerdicts: templateVerdicts ?? this.templateVerdicts,
    boxSuggestions: boxSuggestions ?? this.boxSuggestions,
  );

  static const _unset = Object();

  /// The state before the first round: settings, sets, templates, the
  /// devices' readiness and the feedback on the templates stay, everything
  /// played is gone.
  /// The party the host ended early: a round that is not settled gives no
  /// points, the settled ones stay.
  MemeState cancelled() => phase == MemePhase.finished
      ? this
      : copyWith(
          phase: MemePhase.finished,
          results: history.lastOrNull ?? const [],
          deadlineMicros: null,
          votesCompleteAtMicros: null,
          // A finale without its result has no winner.
          finale: finale?.tally == null ? null : finale,
        );

  /// This party after the host merged player [source] into [target]: the
  /// memes of settled rounds belong to [target], and so does the place in the
  /// round on stage when [target] had none.
  MemeState withPlayerMerged(String source, String target) {
    String moved(String id) => id == source ? target : id;
    List<MemeResult> settled(List<MemeResult> results) => [
      for (final result in results) result.withPlayerMerged(source, target),
    ];
    Map<String, V> keyed<V>(Map<String, V> map) => {
      for (final MapEntry(:key, :value) in map.entries)
        if (key != source || !map.containsKey(target)) moved(key): value,
    };
    final takesOver =
        assignments.containsKey(source) && !assignments.containsKey(target);
    final merged = copyWith(
      results: settled(results),
      history: [for (final round in history) settled(round)],
      finale: finale?.withPlayerMerged(source, target),
    );
    if (!takesOver) return merged;
    return merged.copyWith(
      assignments: keyed(assignments),
      rerollsUsed: keyed(rerollsUsed),
      rerollQueue: keyed(rerollQueue),
      entries: keyed(entries),
      votingOrder: [for (final id in votingOrder) moved(id)],
      votes: keyed({
        for (final MapEntry(:key, :value) in votes.entries) key: keyed(value),
      }),
      buddies: {
        for (final MapEntry(:key, :value) in keyed(buddies).entries)
          key: moved(value),
      },
      guesses: keyed({
        for (final MapEntry(:key, :value) in guesses.entries)
          key: {
            for (final MapEntry(key: voter, value: guess) in keyed(
              value,
            ).entries)
              voter: moved(guess),
          },
      }),
    );
  }

  MemeState reset() => MemeState(
    sets: sets,
    templates: templates,
    rounds: rounds,
    writeSeconds: writeSeconds,
    voteSeconds: voteSeconds,
    rerolls: rerolls,
    extraTexts: extraTexts,
    scoring: scoring,
    noTimeLimits: noTimeLimits,
    manualVoting: manualVoting,
    style: style,
    shuffleStyle: shuffleStyle,
    missingSets: missingSets,
    templateVerdicts: templateVerdicts,
    boxSuggestions: boxSuggestions,
    rerolledCounts: rerolledCounts,
    handedInCounts: handedInCounts,
    serverSetIds: serverSetIds,
    downloadLinks: downloadLinks,
    setSizes: setSizes,
    weights: weights,
    quizWeights: quizWeights,
    streamed: streamed,
    playsFinale: playsFinale,
    finalePoints: finalePoints,
    playsGuess: playsGuess,
    guessPoints: guessPoints,
    playsRerollBonus: playsRerollBonus,
    rerollBonusPoints: rerollBonusPoints,
  );

  /// The lobby state of [format] with the playable [templates] (without
  /// bytes). [serverSets] are the sets of the format that are played from
  /// the server, as its catalog names them (their version and name replace
  /// the ones the quiz stored). [setSizes] says how many of the [templates]
  /// (set by set, in the order of the format) belong to each set.
  factory MemeState.start(
    MemeFormat format,
    Iterable<MemeImage> templates, {
    Iterable<MemeSetRef> serverSets = const [],
    Map<String, int> setSizes = const {},
  }) {
    final server = {for (final ref in serverSets) ref.id: ref};
    return MemeState(
      sets: [for (final ref in format.sets) server[ref.id] ?? ref],
      serverSetIds: {
        for (final ref in format.sets)
          if (server.containsKey(ref.id)) ref.id,
      },
      templates: {
        for (final template in templates) template.id: template.withoutData(),
      },
      rounds: format.rounds,
      writeSeconds: format.writeSeconds,
      voteSeconds: format.voteSeconds,
      rerolls: format.rerolls,
      extraTexts: format.extraTexts,
      setSizes: setSizes,
      weights: format.weights,
      quizWeights: format.weights,
    );
  }

  /// What a TV may see: the meme on stage without its author, the results
  /// once revealed; who captions a template (not which), no captions in
  /// progress, ratings or counts.
  MemeState forGuests() {
    final shown = votingOrder.take(
      phase == MemePhase.voting ? votingIndex + 1 : 0,
    );
    return MemeState(
      sets: sets,
      streamed: streamed,
      downloadLinks: downloadLinks,
      templates: {
        for (final id in [
          for (final author in shown) ?entries[author]?.imageId,
        ])
          id: ?templates[id],
        for (final result in [...results, ...finaleMemes])
          result.entry.imageId: ?templates[result.entry.imageId],
      },
      finale: finale?.forGuests(),
      rounds: rounds,
      writeSeconds: writeSeconds,
      voteSeconds: voteSeconds,
      rerolls: rerolls,
      extraTexts: extraTexts,
      scoring: scoring,
      noTimeLimits: noTimeLimits,
      style: style,
      shuffleStyle: shuffleStyle,
      phase: phase,
      round: round,
      // Who plays the round, so every device counts "3 of 5 handed in"
      // alike; the template stays with its player.
      assignments: {for (final player in assignments.keys) player: ''},
      // While writing: who handed in (not what), for the status lines. In
      // the vote the memes sit in anonymous slots; only the one on stage is
      // filled.
      entries: phase == MemePhase.voting
          ? {
              for (var i = 0; i < votingOrder.length; i++)
                '$i': i == votingIndex
                    ? entries[votingOrder[i]]!.withAuthor(null)
                    : const MemeEntry(imageId: ''),
            }
          : {
              for (final author in entries.keys)
                author: const MemeEntry(imageId: ''),
            },
      votingOrder: [
        // Anonymous slots; the order itself would reveal the authors.
        for (var i = 0; i < votingOrder.length; i++) '$i',
      ],
      votingIndex: votingIndex,
      votes: {
        if (currentAuthorId case final author?)
          '$votingIndex': {
            for (final voter in votes[author]?.keys ?? const <String>[])
              voter: MemeVote.neutral,
          },
      },
      playsRerollBonus: playsRerollBonus,
      rerollBonusPoints: rerollBonusPoints,
      playsGuess: playsGuess,
      guessPoints: guessPoints,
      guesses: {
        if (currentAuthorId case final author? when guessesAuthors)
          '$votingIndex': {
            for (final voter in guesses[author]?.keys ?? const <String>[])
              voter: '',
          },
      },
      deadlineMicros: deadlineMicros,
      manualVoting: manualVoting,
      votesCompleteAtMicros: votesCompleteAtMicros,
      phaseStartedAtMicros: phaseStartedAtMicros,
      results: results,
      history: history,
    );
  }

  /// What the player [playerId] may see: the public view plus the own
  /// template, texts, rerolls, ratings and Meme Buddy.
  MemeState personalizedFor(String playerId) {
    final public = forGuests();
    final own = assignments[playerId];
    final current = currentAuthorId;
    final ahead = prefetchFor(playerId);
    return public.copyWith(
      templates: {
        ...public.templates,
        if (own != null && templates[own] != null) own: templates[own]!,
        // Streamed (#211): what the device loads ahead, and the templates of
        // the rounds played, so a device without the sets can show them.
        if (streamed) ...{
          for (final id in ahead) id: ?templates[id],
          for (final round in history)
            for (final result in round)
              result.entry.imageId: ?templates[result.entry.imageId],
        },
      },
      prefetch: ahead,
      finale: finale?.personalizedFor(playerId),
      assignments: {...public.assignments, playerId: ?own},
      rerollsUsed: {playerId: ?rerollsUsed[playerId]},
      entries: {...public.entries, playerId: ?entries[playerId]},
      votes: {
        if (current != null)
          '$votingIndex': {
            ...?public.votes['$votingIndex'],
            playerId: ?votes[current]?[playerId],
          },
      },
      guesses: {
        if (current != null && guessesAuthors)
          '$votingIndex': {
            ...?public.guesses['$votingIndex'],
            playerId: ?guesses[current]?[playerId],
          },
      },
      ownMemeOnStage: current == playerId,
      missingSets: {playerId: ?missingSets[playerId]},
      templateVerdicts: {
        if (own != null)
          if (templateVerdicts[own]?[playerId] case final verdict?)
            own: {playerId: verdict},
      },
      buddies: {
        // Only whether the own buddy went to the meme on stage.
        if (buddies[playerId] case final author?)
          playerId: author == current ? '$votingIndex' : '',
      },
    );
  }

  /// Serializes the state.
  JsonMap toJson() => {
    'sets': [for (final set in sets) set.toJson()],
    'templates': [
      for (final template in templates.values)
        template.withoutData().toJson(includeData: false),
    ],
    'rounds': rounds,
    'writeSeconds': writeSeconds,
    'voteSeconds': voteSeconds,
    'rerolls': rerolls,
    'extraTexts': extraTexts,
    'extraTextsThisRound': ?extraTextsThisRound,
    if (downloadLinks.isNotEmpty) 'downloadLinks': downloadLinks,
    if (setSizes.isNotEmpty) 'setSizes': setSizes,
    if (weights.isNotEmpty) 'weights': weights,
    if (quizWeights.isNotEmpty) 'quizWeights': quizWeights,
    'scoring': scoring.toJson(),
    'noTimeLimits': noTimeLimits,
    'style': style.name,
    if (shuffleStyle) 'shuffleStyle': true,
    'phase': phase.name,
    'round': round,
    'assignments': assignments,
    'rerollsUsed': rerollsUsed,
    'entries': {
      for (final entry in entries.entries) entry.key: entry.value.toJson(),
    },
    'votingOrder': votingOrder,
    'votingIndex': votingIndex,
    'votes': {
      for (final entry in votes.entries)
        entry.key: {
          for (final vote in entry.value.entries) vote.key: vote.value.name,
        },
    },
    'buddies': buddies,
    'deadlineMicros': deadlineMicros,
    'usedCounts': usedCounts,
    if (rerolledCounts.isNotEmpty) 'rerolledCounts': rerolledCounts,
    if (handedInCounts.isNotEmpty) 'handedInCounts': handedInCounts,
    'shownCounts': shownCounts,
    'results': [for (final result in results) result.toJson()],
    if (history.isNotEmpty)
      'history': [
        for (final round in history)
          [for (final result in round) result.toJson()],
      ],
    'missingSets': missingSets,
    if (ownMemeOnStage) 'ownMemeOnStage': true,
    if (templateVerdicts.isNotEmpty)
      'templateVerdicts': {
        for (final entry in templateVerdicts.entries)
          entry.key: {
            for (final verdict in entry.value.entries)
              verdict.key: verdict.value.name,
          },
      },
    if (boxSuggestions.isNotEmpty)
      'boxSuggestions': [for (final s in boxSuggestions) s.toJson()],
    if (serverSetIds.isNotEmpty) 'serverSets': serverSetIds.toList(),
    if (votingLateness.isNotEmpty) 'votingLateness': votingLateness,
    if (manualVoting) 'manualVoting': true,
    'votesCompleteAtMicros': ?votesCompleteAtMicros,
    'phaseStartedAtMicros': ?phaseStartedAtMicros,
    if (streamed) 'streamed': true,
    if (upcoming.isNotEmpty) 'upcoming': upcoming,
    if (rerollQueue.isNotEmpty) 'rerollQueue': rerollQueue,
    if (prefetch.isNotEmpty) 'prefetch': prefetch,
    if (playsFinale) 'playsFinale': true,
    if (finalePoints != 0) 'finalePoints': finalePoints,
    'finale': ?finale?.toJson(),
    if (playsGuess) 'playsGuess': true,
    if (guessPoints != MemeGuessResult.defaultPoints)
      'guessPoints': guessPoints,
    if (guesses.isNotEmpty) 'guesses': guesses,
    if (playsRerollBonus) 'playsRerollBonus': true,
    if (rerollBonusPoints != MemeRerollBonus.defaultPoints)
      'rerollBonusPoints': rerollBonusPoints,
  };

  @override
  List<Object?> get props => [
    sets,
    templates,
    rounds,
    writeSeconds,
    voteSeconds,
    rerolls,
    extraTexts,
    scoring,
    noTimeLimits,
    style,
    shuffleStyle,
    phase,
    round,
    assignments,
    rerollsUsed,
    entries,
    votingOrder,
    votingIndex,
    votes,
    buddies,
    deadlineMicros,
    usedCounts,
    rerolledCounts,
    handedInCounts,
    shownCounts,
    results,
    history,
    missingSets,
    ownMemeOnStage,
    templateVerdicts,
    votingLateness,
    manualVoting,
    votesCompleteAtMicros,
    phaseStartedAtMicros,
    downloadLinks,
    extraTextsThisRound,
    setSizes,
    weights,
    quizWeights,
    boxSuggestions,
    serverSetIds,
    streamed,
    upcoming,
    rerollQueue,
    prefetch,
    playsFinale,
    finalePoints,
    finale,
    playsGuess,
    guessPoints,
    guesses,
    playsRerollBonus,
    rerollBonusPoints,
  ];
}

Map<String, T> _readMap<T>(
  JsonMap json,
  String key,
  T Function(Object? value) decode,
) {
  final value = json[key];
  if (value == null) return const {};
  if (value is! Map<String, Object?>) {
    throw JsonContractException('"$key" muss ein Objekt sein.');
  }
  try {
    return {for (final entry in value.entries) entry.key: decode(entry.value)};
  } on TypeError {
    throw JsonContractException('"$key" enthält ungültige Werte.');
  }
}
