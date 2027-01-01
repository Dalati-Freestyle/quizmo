/// State of the round that is currently on stage.
library;

import 'package:equatable/equatable.dart';

import 'answer.dart';
import 'buzzer_duel.dart';
import 'buzzer_release.dart';
import 'json.dart';
import 'media_attachment.dart';
import '../engine/scoring_rules.dart';
import 'question.dart';
import 'question_hint.dart';
import 'snowflake.dart';

const Object _unset = Object();

/// Lifecycle of a single round.
enum RoundStatus {
  /// No question is on stage.
  idle,

  /// The question is visible and player input is accepted.
  acceptingAnswers,

  /// Input is closed while the host judges answers or prepares the reveal.
  locked,

  /// The solution is public and the points are booked.
  revealed;

  /// Whether new submissions are still accepted.
  bool get acceptsInput => this == RoundStatus.acceptingAnswers;

  /// Restores a status from its wire name.
  static RoundStatus fromName(String name) => RoundStatus.values.firstWhere(
    (status) => status.name == name,
    orElse: () => throw JsonContractException('Unknown round status "$name".'),
  );
}

/// Everything that belongs to the question currently on stage.
final class RoundState extends Equatable {
  /// Creates a round state.
  const RoundState({
    this.question,
    this.status = RoundStatus.idle,
    this.startedAtHostMicros,
    this.buzzerQueue = const [],
    this.answers = const {},
    this.activePlayerId,
    this.lockedOutPlayerIds = const {},
    this.resolvedAttempts = 0,
    this.buzzerAnswerCorrect = false,
    this.buzzerOpenForAll = false,
    this.buzzerVerdicts = const {},
    this.answerVerdicts = const {},
    this.recoverySoftTimer = false,
    this.timerRestartedAtHostMicros,
    this.acceptedElapsedMicros = const {},
    this.snowflake,
    this.hiddenAnswerCount = 0,
    this.verbal = false,
    this.hintTimesMicros = const [],
    this.replacedAnswers = const [],
    this.answerDeadlineMicros,
    this.adoptedPlayerIds = const {},
    this.showsQuestionMedia = false,
    this.revealStages = const [],
    this.gallery = const [],
    this.votes = const {},
    this.checkingLate = false,
    this.release,
    this.duel,
  });

  /// Restores a round from [json].
  factory RoundState.fromJson(JsonMap json) => RoundState(
    hiddenAnswerCount: json.readIntOrNull('hiddenAnswerCount') ?? 0,
    verbal: json.readBool('verbal', orElse: false),
    hintTimesMicros: json['hintTimesMicros'] == null
        ? const []
        : json.readIntList('hintTimesMicros'),
    replacedAnswers: json['replacedAnswers'] == null
        ? const []
        : json.readList('replacedAnswers', AnswerSubmission.fromJson),
    answerDeadlineMicros: json.readIntOrNull('answerDeadlineMicros'),
    adoptedPlayerIds: json['adoptedPlayerIds'] == null
        ? const {}
        : json.readStringList('adoptedPlayerIds').toSet(),
    showsQuestionMedia: json.readBool('showsQuestionMedia', orElse: false),
    checkingLate: json.readBool('checkingLate', orElse: false),
    release: switch (json.readObjectOrNull('release')) {
      final JsonMap value => BuzzerRelease.fromJson(value),
      null => null,
    },
    duel: switch (json.readObjectOrNull('duel')) {
      final JsonMap value => BuzzerDuel.fromJson(value),
      null => null,
    },
    gallery: json['gallery'] == null
        ? const []
        : json.readList('gallery', GalleryEntry.fromJson),
    votes: json['votes'] == null
        ? const {}
        : {
            for (final entry in json.readObject('votes').entries)
              entry.key: entry.value! as String,
          },
    revealStages: json['revealStages'] == null
        ? const []
        : json.readList('revealStages', MediaAsset.fromJson),
    snowflake: switch (json.readStringOrNull('snowflake')) {
      final name? => SnowflakeScoring.fromName(name),
      null => null,
    },
    recoverySoftTimer: json.readBool('recoverySoftTimer'),
    timerRestartedAtHostMicros: json.readIntOrNull(
      'timerRestartedAtHostMicros',
    ),
    acceptedElapsedMicros: json['acceptedElapsedMicros'] == null
        ? const {}
        : json.readIntMap('acceptedElapsedMicros'),
    question: switch (json.readObjectOrNull('question')) {
      final JsonMap value => Question.fromJson(value),
      null => null,
    },
    status: RoundStatus.fromName(json.readString('status')),
    startedAtHostMicros: json.readIntOrNull('startedAtHostMicros'),
    buzzerQueue: json.readList('buzzerQueue', BuzzerPress.fromJson),
    answers: json.readMap('answers', AnswerSubmission.fromJson),
    activePlayerId: json.readStringOrNull('activePlayerId'),
    lockedOutPlayerIds: json.readStringList('lockedOutPlayerIds').toSet(),
    resolvedAttempts: json.readInt('resolvedAttempts'),
    buzzerAnswerCorrect: json.readBool('buzzerAnswerCorrect'),
    buzzerOpenForAll: json.readBool('buzzerOpenForAll'),
    buzzerVerdicts: json['buzzerVerdicts'] == null
        ? const {}
        : json.readIntMap('buzzerVerdicts'),
    answerVerdicts: json['answerVerdicts'] == null
        ? const {}
        : json.readIntMap('answerVerdicts'),
  );

  /// The neutral "nothing on stage" round.
  static const RoundState idle = RoundState();

  /// The question on stage, redacted in player facing snapshots.
  final Question? question;

  /// Current lifecycle position.
  final RoundStatus status;

  /// Instant the round was opened, on the host timeline.
  final int? startedAtHostMicros;

  /// Buzzer presses sorted ascending by `hostTimestampMicros`.
  ///
  /// The sort key is the latency adjusted timestamp, so a press that arrived
  /// late because of a slow link can still win the race.
  final List<BuzzerPress> buzzerQueue;

  /// The answers that count, keyed by the player who sent them.
  ///
  /// When a team shares one answer (`GameState.sharesTeamAnswers`) it holds at
  /// most one entry per team: the last one. Otherwise the first answer of each
  /// player counts.
  final Map<String, AnswerSubmission> answers;

  /// Player that currently holds the floor, if any.
  final String? activePlayerId;

  /// Players that already buzzed and missed this round.
  final Set<String> lockedOutPlayerIds;

  /// Number of buzzer answers the quizmaster already judged this round.
  ///
  /// Doubles as the rank handed to the scoring rule, so a steal after two
  /// failed attempts is automatically worth less than the first press.
  final int resolvedAttempts;
  final bool buzzerAnswerCorrect;

  /// Whether everybody may answer, whoever's turn it is: the host reopened
  /// the buzzer for all, or the board opens the question for everybody (also
  /// questions without a buzzer; the name stays for saved games).
  final bool buzzerOpenForAll;
  final Map<String, int> buzzerVerdicts;

  /// Host decisions for written answers: one for correct, zero for incorrect.
  final Map<String, int> answerVerdicts;
  final bool recoverySoftTimer;
  final int? timerRestartedAtHostMicros;
  // Later timer restarts must not change the scoring time of accepted input.
  final Map<String, int> acceptedElapsedMicros;

  /// Set in a "Biggest Snowflake" round: answers are not compared with a
  /// solution but with each other, and the rarest one wins.
  final SnowflakeScoring? snowflake;

  /// Number of answers withheld from a guest snapshot until the reveal
  /// (poker and snowflake rounds); `0` on the host.
  final int hiddenAnswerCount;

  /// Answers are given aloud and judged by the host (verbal answer mode).
  ///
  /// Players may still type an answer, but every answer is graded manually
  /// and the host may also judge players that did not submit anything.
  final bool verbal;

  /// Host instants at which the hints of the question were shown, in order;
  /// its length is the number of hints on stage.
  final List<int> hintTimesMicros;

  /// After the reveal the TV shows the solution media; the host may switch
  /// back to the media of the question. Public, reset with every question.
  final bool showsQuestionMedia;

  /// The submissions of a creative task in a mixed order (#101), set when
  /// the answers close. Guests get them without the authors until the
  /// reveal.
  final List<GalleryEntry> gallery;

  /// Votes of a creative task judged by vote: voter (team or player) →
  /// gallery entry. Guests only get them with the reveal.
  final Map<String, String> votes;

  /// Whether the players vote right now.
  bool get voting =>
      status == RoundStatus.locked &&
      (question?.judgedByVote ?? false) &&
      gallery.isNotEmpty;

  /// Votes per gallery entry.
  Map<String, int> get voteCounts {
    final counts = <String, int>{};
    for (final target in votes.values) {
      counts[target] = (counts[target] ?? 0) + 1;
    }
    return counts;
  }

  /// Hidden stages of the question's picture (#100), most hidden first. The
  /// host keeps their bytes; guest snapshots only references
  /// (`GameState.redactedForPlayers`). Empty without a step by step reveal.
  final List<MediaAsset> revealStages;

  /// Share of the points an answer given at host instant [hostMicros] keeps
  /// under a picture reveal with `deductPoints` (#100); 1 otherwise.
  double revealPointShareAt(int hostMicros) {
    final reveal = question?.pictureReveal;
    if (reveal == null || question?.ownPicture == null) return 1;
    return reveal.pointShareAt(
      timerElapsedAt(hostMicros),
      reveal.totalFor(question!.timeLimit),
    );
  }

  /// Stage of the picture reveal at host instant [hostMicros]: 0 (most
  /// hidden) to `steps` (the original); `null` without a reveal. After the
  /// reveal of the round the original is shown.
  int? revealStageAt(int hostMicros) {
    final reveal = question?.pictureReveal;
    if (reveal == null || question?.ownPicture == null) return null;
    if (status == RoundStatus.revealed) return reveal.steps;
    if (timerStartedAtHostMicros == null) return 0;
    return reveal.stageAt(
      timerElapsedAt(hostMicros),
      reveal.totalFor(question!.timeLimit),
    );
  }

  /// Answers of the round that a team replaced, in no particular order.
  /// Host only: guests never receive them in a snapshot.
  final List<AnswerSubmission> replacedAnswers;

  /// Host instant at which the answers close by themselves, because every team
  /// answered; until then teams may still replace their answer.
  final int? answerDeadlineMicros;

  /// Time is up, and the host waits a moment for presses and answers given
  /// before the end that are still under way (#235). Public: every screen
  /// says so, nothing can be entered any more and nothing is revealed.
  final bool checkingLate;

  /// When the buzzer opens (#231), `null` for other questions and for hosts
  /// of older versions, whose buzzers open with the question.
  final BuzzerRelease? release;

  /// The duel between presses of the same moment (#234): it runs while the
  /// round is locked and nobody has the floor, and stays with its winner until
  /// the buzzer opens again.
  final BuzzerDuel? duel;

  /// Whether the buzzer is visible but nobody may press yet at [hostMicros].
  bool buzzerHeldAt(int hostMicros) =>
      status.acceptsInput && (release?.holdsAt(hostMicros) ?? false);

  /// Players whose entry in [answers] was never sent: their input was taken
  /// over when the answers closed.
  final Set<String> adoptedPlayerIds;

  /// Everything that was submitted, including replaced answers.
  Iterable<AnswerSubmission> get allSubmissions =>
      answers.values.followedBy(replacedAnswers);

  /// The last answer [playerId] sent, replaced or not.
  AnswerSubmission? lastSubmissionOf(String? playerId) {
    AnswerSubmission? last;
    for (final answer in allSubmissions) {
      if (answer.playerId == playerId &&
          (last == null || compareAnswerOrder(answer, last) > 0)) {
        last = answer;
      }
    }
    return last;
  }

  /// Number of hints the guests currently see.
  int get shownHintCount {
    final total = question?.hints.length ?? 0;
    return hintTimesMicros.length < total ? hintTimesMicros.length : total;
  }

  /// The hints the guests currently see, in order.
  List<QuestionHint> get shownHints =>
      question?.hints.sublist(0, shownHintCount) ?? const [];

  /// The hint the host may show next, `null` when none is left.
  QuestionHint? get nextHint =>
      question?.hints.skip(shownHintCount).firstOrNull;

  /// Points a correct answer given at [hostMicros] earns less, i.e. the cost
  /// of the hints that were already shown at that instant.
  int hintDeductionAt(int hostMicros) {
    var total = 0;
    for (final (index, hint) in shownHints.indexed) {
      if (hintTimesMicros[index] <= hostMicros) total += hint.cost;
    }
    return total;
  }

  /// Points a correct answer given now earns less.
  int get hintDeduction =>
      shownHints.fold(0, (total, hint) => total + hint.cost);

  /// Whether the host judges the answers of this round instead of the
  /// question's own evaluation. Buzzer rounds are always judged live.
  bool get manualGrading {
    final current = question;
    if (current == null || current is BuzzerQuestion) return false;
    return verbal || current.requiresManualGrading;
  }

  /// Number of submitted answers, including withheld ones.
  int get answerCount => answers.length + hiddenAnswerCount;

  /// The distinct answers of a snowflake round, rarest first; empty in every
  /// other round.
  List<SnowflakeGroup> get snowflakeGroups {
    final current = question;
    final scoring = snowflake;
    if (current == null || scoring == null) return const [];
    final keys = <String, String>{
      for (final answer in answers.values)
        answer.playerId: ?current.uniquenessKey(answer),
    };
    final shares = snowflakeShares(
      keys,
      graded: scoring == SnowflakeScoring.graded,
    );
    final members = <String, List<String>>{};
    for (final entry in keys.entries) {
      (members[entry.value] ??= []).add(entry.key);
    }
    return [
      for (final entry in members.entries)
        SnowflakeGroup(
          key: entry.key,
          playerIds: entry.value,
          share: shares[entry.value.first]!,
        ),
    ]..sort((a, b) {
      final bySize = a.playerIds.length.compareTo(b.playerIds.length);
      return bySize != 0 ? bySize : a.key.compareTo(b.key);
    });
  }

  /// When the time of the question started; `null` while the buzzer is held
  /// for devices that are getting ready.
  int? get timerStartedAtHostMicros => (release?.isWaiting ?? false)
      ? null
      : timerRestartedAtHostMicros ?? startedAtHostMicros;
  bool get hasSoftTimer => recoverySoftTimer || question?.softTimeLimit == true;

  /// Number of submitted answers still awaiting a host decision.
  int get pendingGradeCount => manualGrading
      ? answers.keys.where((id) => !answerVerdicts.containsKey(id)).length
      : 0;

  /// Returns the effective accuracy, or `null` while manual grading is pending.
  double? accuracyFor(AnswerSubmission answer) {
    final current = question;
    if (current == null) return null;
    if (snowflake != null) {
      // Guests only receive the answers of the others with the reveal.
      for (final group in snowflakeGroups) {
        if (group.playerIds.contains(answer.playerId)) return group.share;
      }
      return null;
    }
    if (current.judgedByVote) {
      // The share of the votes, the most voted submission scores fully.
      final counts = voteCounts;
      final most = counts.values.fold(0, (a, b) => a > b ? a : b);
      final entry = gallery
          .where((entry) => entry.playerId == answer.playerId)
          .firstOrNull;
      if (entry == null || most == 0) return 0;
      return (counts[entry.id] ?? 0) / most;
    }
    return manualGrading
        ? answerVerdicts[answer.playerId]?.toDouble()
        : current.accuracy(answer);
  }

  /// The fastest press, or `null` while nobody buzzed.
  BuzzerPress? get fastestPress =>
      buzzerQueue.isEmpty ? null : buzzerQueue.first;

  /// The next press that is allowed to take the floor, or `null`.
  BuzzerPress? get nextCandidate {
    for (final press in buzzerQueue) {
      if (!lockedOutPlayerIds.contains(press.playerId)) return press;
    }
    return null;
  }

  /// Zero based buzzer rank of [playerId], or `-1` when they did not buzz.
  int rankOf(String playerId) =>
      buzzerQueue.indexWhere((press) => press.playerId == playerId);

  /// Whether [playerId] already produced input for this round.
  bool hasSubmitted(String playerId) =>
      lastSubmissionOf(playerId) != null || rankOf(playerId) >= 0;

  /// Time between the round start (the moment the buzzer opened) and
  /// [hostMicros].
  Duration elapsedAt(int hostMicros) => _elapsedSince(
    release == null ? startedAtHostMicros : timerStartedAtHostMicros,
    hostMicros,
  );

  Duration timerElapsedAt(int hostMicros) =>
      _elapsedSince(timerStartedAtHostMicros, hostMicros);

  Duration _elapsedSince(int? startedAt, int hostMicros) {
    if (startedAt == null) return Duration.zero;
    final elapsed = hostMicros - startedAt;
    return Duration(microseconds: elapsed < 0 ? 0 : elapsed);
  }

  /// Gap between [press] and the fastest press of the round.
  Duration gapToFastest(BuzzerPress press) {
    final fastest = fastestPress;
    if (fastest == null) return Duration.zero;
    // The winner of a duel may have pressed a hair later.
    final gap = press.hostTimestampMicros - fastest.hostTimestampMicros;
    return Duration(microseconds: gap < 0 ? 0 : gap);
  }

  /// Returns a copy with the given fields replaced.
  RoundState copyWith({
    Object? question = _unset,
    RoundStatus? status,
    Object? startedAtHostMicros = _unset,
    List<BuzzerPress>? buzzerQueue,
    Map<String, AnswerSubmission>? answers,
    Object? activePlayerId = _unset,
    Set<String>? lockedOutPlayerIds,
    int? resolvedAttempts,
    bool? buzzerAnswerCorrect,
    bool? buzzerOpenForAll,
    Map<String, int>? buzzerVerdicts,
    Map<String, int>? answerVerdicts,
    bool? recoverySoftTimer,
    Object? timerRestartedAtHostMicros = _unset,
    Map<String, int>? acceptedElapsedMicros,
    int? hiddenAnswerCount,
    bool? verbal,
    List<int>? hintTimesMicros,
    List<AnswerSubmission>? replacedAnswers,
    Object? answerDeadlineMicros = _unset,
    Set<String>? adoptedPlayerIds,
    bool? showsQuestionMedia,
    List<MediaAsset>? revealStages,
    List<GalleryEntry>? gallery,
    Map<String, String>? votes,
    bool? checkingLate,
    Object? release = _unset,
    Object? duel = _unset,
  }) => RoundState(
    duel: identical(duel, _unset) ? this.duel : duel as BuzzerDuel?,
    release: identical(release, _unset)
        ? this.release
        : release as BuzzerRelease?,
    checkingLate: checkingLate ?? this.checkingLate,
    adoptedPlayerIds: adoptedPlayerIds ?? this.adoptedPlayerIds,
    showsQuestionMedia: showsQuestionMedia ?? this.showsQuestionMedia,
    revealStages: revealStages ?? this.revealStages,
    gallery: gallery ?? this.gallery,
    votes: votes ?? this.votes,
    replacedAnswers: replacedAnswers ?? this.replacedAnswers,
    answerDeadlineMicros: identical(answerDeadlineMicros, _unset)
        ? this.answerDeadlineMicros
        : answerDeadlineMicros as int?,
    hintTimesMicros: hintTimesMicros ?? this.hintTimesMicros,
    snowflake: snowflake,
    verbal: verbal ?? this.verbal,
    hiddenAnswerCount: hiddenAnswerCount ?? this.hiddenAnswerCount,
    question: identical(question, _unset)
        ? this.question
        : question as Question?,
    status: status ?? this.status,
    startedAtHostMicros: identical(startedAtHostMicros, _unset)
        ? this.startedAtHostMicros
        : startedAtHostMicros as int?,
    buzzerQueue: buzzerQueue ?? this.buzzerQueue,
    answers: answers ?? this.answers,
    activePlayerId: identical(activePlayerId, _unset)
        ? this.activePlayerId
        : activePlayerId as String?,
    lockedOutPlayerIds: lockedOutPlayerIds ?? this.lockedOutPlayerIds,
    resolvedAttempts: resolvedAttempts ?? this.resolvedAttempts,
    buzzerAnswerCorrect: buzzerAnswerCorrect ?? this.buzzerAnswerCorrect,
    buzzerOpenForAll: buzzerOpenForAll ?? this.buzzerOpenForAll,
    buzzerVerdicts: buzzerVerdicts ?? this.buzzerVerdicts,
    answerVerdicts: answerVerdicts ?? this.answerVerdicts,
    recoverySoftTimer: recoverySoftTimer ?? this.recoverySoftTimer,
    timerRestartedAtHostMicros: identical(timerRestartedAtHostMicros, _unset)
        ? this.timerRestartedAtHostMicros
        : timerRestartedAtHostMicros as int?,
    acceptedElapsedMicros: acceptedElapsedMicros ?? this.acceptedElapsedMicros,
  );

  /// Serializes the round.
  JsonMap toJson() => {'question': question?.toJson(), ..._ownJson()};

  /// The round of a saved game, which names its question only. An [archived]
  /// round leaves out the stages of its picture: only the round on stage
  /// shows them, and they weigh more than the rest of the save.
  JsonMap toReferenceJson({bool archived = false}) => {
    ..._ownJson(withStages: !archived),
    'questionId': question?.id,
  };

  JsonMap _ownJson({bool withStages = true}) => {
    'status': status.name,
    'startedAtHostMicros': startedAtHostMicros,
    'buzzerQueue': buzzerQueue
        .map((press) => press.toJson())
        .toList(growable: false),
    'answers': answers.map((key, value) => MapEntry(key, value.toJson())),
    'activePlayerId': activePlayerId,
    'lockedOutPlayerIds': lockedOutPlayerIds.toList(growable: false),
    'resolvedAttempts': resolvedAttempts,
    'buzzerAnswerCorrect': buzzerAnswerCorrect,
    'buzzerOpenForAll': buzzerOpenForAll,
    'buzzerVerdicts': buzzerVerdicts,
    'answerVerdicts': answerVerdicts,
    'recoverySoftTimer': recoverySoftTimer,
    'timerRestartedAtHostMicros': timerRestartedAtHostMicros,
    'acceptedElapsedMicros': acceptedElapsedMicros,
    // Only written when set: saved games of older versions stay complete.
    if (snowflake != null) 'snowflake': snowflake!.name,
    if (hiddenAnswerCount != 0) 'hiddenAnswerCount': hiddenAnswerCount,
    if (verbal) 'verbal': true,
    if (hintTimesMicros.isNotEmpty) 'hintTimesMicros': hintTimesMicros,
    if (replacedAnswers.isNotEmpty)
      'replacedAnswers': [
        for (final answer in replacedAnswers) answer.toJson(),
      ],
    if (adoptedPlayerIds.isNotEmpty)
      'adoptedPlayerIds': adoptedPlayerIds.toList(growable: false),
    if (answerDeadlineMicros != null)
      'answerDeadlineMicros': answerDeadlineMicros,
    if (showsQuestionMedia) 'showsQuestionMedia': true,
    if (checkingLate) 'checkingLate': true,
    if (release case final release?) 'release': release.toJson(),
    if (duel case final duel?) 'duel': duel.toJson(),
    if (gallery.isNotEmpty)
      'gallery': [for (final entry in gallery) entry.toJson()],
    if (votes.isNotEmpty) 'votes': votes,
    if (withStages && revealStages.isNotEmpty)
      'revealStages': [
        for (final stage in revealStages)
          {...stage.toJson(), 'aspectRatio': ?stage.aspectRatio},
      ],
  };

  @override
  List<Object?> get props => [
    question,
    status,
    startedAtHostMicros,
    buzzerQueue,
    answers,
    activePlayerId,
    lockedOutPlayerIds,
    resolvedAttempts,
    buzzerAnswerCorrect,
    buzzerOpenForAll,
    buzzerVerdicts,
    answerVerdicts,
    recoverySoftTimer,
    timerRestartedAtHostMicros,
    acceptedElapsedMicros,
    snowflake,
    hiddenAnswerCount,
    verbal,
    hintTimesMicros,
    replacedAnswers,
    answerDeadlineMicros,
    adoptedPlayerIds,
    showsQuestionMedia,
    revealStages,
    gallery,
    votes,
    checkingLate,
    release,
    duel,
  ];
}

/// One submission of a creative task in the gallery (#101).
final class GalleryEntry extends Equatable {
  const GalleryEntry({
    required this.id,
    this.playerId,
    this.assetId,
    this.mimeType = 'image/jpeg',
    this.text = '',
    this.aspectRatio,
  });

  factory GalleryEntry.fromJson(JsonMap json) => GalleryEntry(
    id: json.readString('id'),
    playerId: json.readStringOrNull('playerId'),
    assetId: json.readStringOrNull('assetId'),
    mimeType: json.readStringOrNull('mimeType') ?? 'image/jpeg',
    text: json.readStringOrNull('text') ?? '',
    aspectRatio: (json['aspectRatio'] as num?)?.toDouble(),
  );

  /// Anonymous id, the target of a vote.
  final String id;

  /// Author; `null` for guests until the reveal.
  final String? playerId;

  /// The picture (served like other media while the gallery is on).
  final String? assetId;
  final String mimeType;
  final String text;
  final double? aspectRatio;

  /// The picture as a media reference (bytes stay on the host).
  ImageAttachment? get picture => assetId == null
      ? null
      : ImageAttachment(
          asset: MediaAsset(
            id: assetId!,
            mimeType: mimeType,
            sentAspectRatio: aspectRatio,
          ),
        );

  GalleryEntry anonymous() => GalleryEntry(
    id: id,
    assetId: assetId,
    mimeType: mimeType,
    text: text,
    aspectRatio: aspectRatio,
  );

  JsonMap toJson() => {
    'id': id,
    if (playerId != null) 'playerId': playerId,
    if (assetId != null) 'assetId': assetId,
    if (assetId != null) 'mimeType': mimeType,
    if (text.isNotEmpty) 'text': text,
    if (aspectRatio != null) 'aspectRatio': aspectRatio,
  };

  @override
  List<Object?> get props => [
    id,
    playerId,
    assetId,
    mimeType,
    text,
    aspectRatio,
  ];
}
