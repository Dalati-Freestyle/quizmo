/// The aggregate session state that the host owns and broadcasts.
library;

import 'package:equatable/equatable.dart';

import '../engine/scoring_rules.dart';
import 'answer.dart';
import 'game_protocol.dart';
import 'jeopardy.dart';
import 'json.dart';
import 'manual_correction.dart';
import 'player.dart';
import 'info_slide.dart';
import 'joker.dart';
import 'knockout.dart';
import 'lobby.dart';
import 'look_style.dart';
import 'meme_game.dart';
import 'media_attachment.dart';
import 'poker.dart';
import 'social.dart';
import 'question.dart';
import 'round.dart';
import 'report_round.dart';
import 'roster_change.dart';
import 'quiz_design.dart';
import 'quiz_format.dart';
import 'score.dart';
import 'snowflake.dart';
import 'color_vision.dart';
import 'team.dart';
import 'warmup.dart';
import 'wrong_penalty.dart';

const Object _unset = Object();

/// How participants compete against each other.
///
/// Modelled as a union so that a future `RelayMode` or `TournamentMode` can
/// carry its own configuration without widening a shared settings bag.
sealed class GameMode extends Equatable {
  /// Const constructor so modes can be used as default values.
  const GameMode();

  /// Display label for the host dashboard.
  String get label;

  /// Serializes the mode.
  JsonMap toJson();

  /// Restores a mode from [json].
  static GameMode fromJson(JsonMap json) => switch (json.readString('mode')) {
    SoloMode._mode => const SoloMode(),
    TeamMode._mode => TeamMode(
      sharedBuzzer: json.readBool('sharedBuzzer', orElse: true),
    ),
    final unknown => throw JsonContractException(
      'Unknown game mode "$unknown".',
    ),
  };
}

/// Every player scores for themselves.
final class SoloMode extends GameMode {
  /// Creates the solo mode.
  const SoloMode();

  static const String _mode = 'solo';

  @override
  String get label => 'Solo';

  @override
  JsonMap toJson() => const {'mode': _mode};

  @override
  List<Object?> get props => const [];
}

/// Players score for their team.
final class TeamMode extends GameMode {
  /// Creates the team mode.
  const TeamMode({this.sharedBuzzer = true});

  static const String _mode = 'team';

  /// Whether one buzzer press locks the whole team out of a second attempt.
  final bool sharedBuzzer;

  @override
  String get label => 'Teams';

  @override
  JsonMap toJson() => {'mode': _mode, 'sharedBuzzer': sharedBuzzer};

  @override
  List<Object?> get props => [sharedBuzzer];
}

/// The complete, serializable snapshot of a hosted session.
///
/// The very same type travels over the web socket; the player facing copy is
/// produced by [redactedForPlayers] so that clients can never read the solution
/// out of their own network tab.
final class GameState extends Equatable {
  /// Creates a session snapshot.
  const GameState({
    this.mode = const SoloMode(),
    this.players = const {},
    this.playerOrder = const [],
    this.teams = const {},
    this.scores = const ScoreState(),
    this.round = RoundState.idle,
    this.questionBank = const [],
    this.totalQuestionCount = 0,
    this.completedQuestionIds = const {},
    this.jeopardy,
    this.poker,
    this.knockout,
    this.meme,
    this.jokers,
    this.slides = const [],
    this.design = QuizDesign.none,
    this.activeSlide,
    this.shownSlideIds = const {},
    this.snowflake,
    this.wrongPenalty,
    this.verbalAnswers = false,
    this.categorySlides = false,
    this.reactionPolicy = ReactionPolicy.betweenQuestions,
    this.chatEnabled = true,
    this.chatOnTv = false,
    this.teamChat = true,
    this.questionRatings = const {},
    this.showAwards = true,
    this.allowAvatars = true,
    this.warmup,
    this.tvSounds = true,
    this.tvLight = false,
    this.tvRoomCode = false,
    this.tvColorVision = ColorVision.off,
    this.lookStyle = LookStyle.quizStandard,
    this.lobbyTotals = const LobbyTotals(),
    this.mutedPlayerIds = const {},
    this.allowTeamRename = true,
    this.allowTeamCreation = true,
    this.rosterLog = const [],
    this.hostTimeMicros = 0,
    this.tvMediaPaused = false,
    this.tvMediaRevision = 0,
    this.tvMediaCommandRevision = 0,
    this.tvMediaSeek,
    this.allAnswersRevision = 0,
    this.isFinished = false,
    this.isStarted = false,
    this.revealMode = SolutionRevealMode.afterEachQuestion,
    this.roundHistory = const [],
    this.recoveryPaused = false,
    this.corrections = const [],
    this.reportRounds = const [],
    this.protocol,
  });

  /// Restores a snapshot from [json].
  factory GameState.fromJson(JsonMap json) => GameState(
    protocol: switch (json.readObjectOrNull('protocol')) {
      final value? => GameProtocol.fromJson(value),
      null => null,
    },
    reportRounds: json['reportRounds'] == null
        ? const []
        : json.readList('reportRounds', ReportRound.fromJson),
    corrections: json['corrections'] == null
        ? const []
        : json.readList('corrections', ManualCorrection.fromJson),
    recoveryPaused: json.readBool('recoveryPaused'),
    allAnswersRevision: json['allAnswersRevision'] == null
        ? 0
        : json.readInt('allAnswersRevision'),
    isFinished: json.readBool('isFinished', orElse: false),
    isStarted: json.readBool('isStarted'),
    revealMode: SolutionRevealMode.fromName(
      json.readStringOrNull('revealMode') ?? 'afterEachQuestion',
    ),
    roundHistory: json['roundHistory'] == null
        ? const []
        : json.readList('roundHistory', RoundState.fromJson),
    mode: GameMode.fromJson(json.readObject('mode')),
    players: json.readMap('players', Player.fromJson),
    playerOrder: json['playerOrder'] == null
        ? const []
        : json.readStringList('playerOrder'),
    teams: json.readMap('teams', Team.fromJson),
    scores: ScoreState.fromJson(json.readObject('scores')),
    round: RoundState.fromJson(json.readObject('round')),
    questionBank: json.readList('questionBank', Question.fromJson),
    totalQuestionCount: json['totalQuestionCount'] == null
        ? 0
        : json.readInt('totalQuestionCount'),
    completedQuestionIds: json.readStringList('completedQuestionIds').toSet(),
    jeopardy: switch (json.readObjectOrNull('jeopardy')) {
      final JsonMap value => JeopardyState.fromJson(value),
      null => null,
    },
    poker: switch (json.readObjectOrNull('poker')) {
      final JsonMap value => PokerState.fromJson(value),
      null => null,
    },
    meme: switch (json.readObjectOrNull('meme')) {
      final JsonMap value => MemeState.fromJson(value),
      null => null,
    },
    knockout: switch (json.readObjectOrNull('knockout')) {
      final JsonMap value => KnockoutState.fromJson(value),
      null => null,
    },
    jokers: switch (json.readObjectOrNull('jokers')) {
      final JsonMap value => JokerState.fromJson(value),
      null => null,
    },
    slides: json['slides'] == null
        ? const []
        : json.readList('slides', InfoSlide.fromJson),
    design: switch (json.readObjectOrNull('design')) {
      final JsonMap value => QuizDesign.fromJson(value),
      null => QuizDesign.none,
    },
    activeSlide: switch (json.readObjectOrNull('activeSlide')) {
      final JsonMap value => InfoSlide.fromJson(value),
      null => null,
    },
    shownSlideIds: json['shownSlideIds'] == null
        ? const {}
        : json.readStringList('shownSlideIds').toSet(),
    snowflake: switch (json.readStringOrNull('snowflake')) {
      final name? => SnowflakeScoring.fromName(name),
      null => null,
    },
    wrongPenalty: WrongPenalty.fromJsonOrNull(
      json.readObjectOrNull('wrongPenalty'),
    ),
    verbalAnswers: json.readBool('verbalAnswers', orElse: false),
    categorySlides: json.readBool('categorySlides', orElse: false),
    reactionPolicy: ReactionPolicy.fromName(
      json.readStringOrNull('reactionPolicy'),
    ),
    chatEnabled: json.readBool('chatEnabled', orElse: true),
    chatOnTv: json.readBool('chatOnTv', orElse: false),
    teamChat: json.readBool('teamChat', orElse: true),
    showAwards: json.readBool('showAwards', orElse: true),
    allowAvatars: json.readBool('allowAvatars', orElse: true),
    warmup: switch (json.readObjectOrNull('warmup')) {
      final value? => WarmupState.fromJson(value),
      null => null,
    },
    questionRatings: switch (json.readObjectOrNull('questionRatings')) {
      null => const {},
      final ratings => {
        for (final id in ratings.keys)
          id: {
            for (final entry in ratings.readObject(id).entries)
              entry.key: entry.value == true,
          },
      },
    },
    tvSounds: json.readBool('tvSounds', orElse: true),
    tvLight: json.readBool('tvLight'),
    tvRoomCode: json.readBool('tvRoomCode'),
    tvColorVision: ColorVision.byName(json.readStringOrNull('tvColorVision')),
    lookStyle: LookStyle.byName(
      json['lookStyle'],
      orElse: LookStyle.quizStandard,
    ),
    lobbyTotals: json['lobbyTotals'] is JsonMap
        ? LobbyTotals.fromJson(json['lobbyTotals'] as JsonMap)
        : const LobbyTotals(),
    mutedPlayerIds: json['mutedPlayerIds'] == null
        ? const {}
        : json.readStringList('mutedPlayerIds').toSet(),
    allowTeamRename: json.readBool('allowTeamRename', orElse: true),
    allowTeamCreation: json.readBool('allowTeamCreation', orElse: true),
    rosterLog: json['rosterLog'] == null
        ? const []
        : json.readList('rosterLog', RosterChange.fromJson),
    hostTimeMicros: json.readInt('hostTimeMicros'),
    tvMediaPaused: json.readBool('tvMediaPaused', orElse: false),
    tvMediaRevision: json['tvMediaRevision'] == null
        ? 0
        : json.readInt('tvMediaRevision'),
    tvMediaCommandRevision: json['tvMediaCommandRevision'] == null
        ? 0
        : json.readInt('tvMediaCommandRevision'),
    tvMediaSeek: switch (json.readObjectOrNull('tvMediaSeek')) {
      final JsonMap seek => TvMediaSeek.fromJson(seek),
      null => null,
    },
  );

  /// Active competition mode.
  final GameMode mode;

  /// Connected and previously connected players, keyed by id.
  final Map<String, Player> players;
  final List<String> playerOrder;

  List<String> get orderedPlayerIds => [
    ...playerOrder.where(players.containsKey),
    ...players.keys.where((id) => !playerOrder.contains(id)),
  ];
  String? participantId(Player? player) =>
      mode is TeamMode ? player?.teamId : player?.id;
  String? participantName(String? id) =>
      mode is TeamMode ? teams[id]?.name : players[id]?.name;
  List<String> get participantIds => mode is TeamMode
      ? {
          ...orderedPlayerIds
              .map((id) => players[id]!.teamId)
              .whereType<String>(),
          ...teams.keys,
        }.toList()
      : orderedPlayerIds;
  List<String> get selectionOrder => [
    ...?jeopardy?.turnOrder.where(participantIds.contains),
    ...participantIds.where(
      (id) => !(jeopardy?.turnOrder.contains(id) ?? false),
    ),
  ];
  bool mayPickQuestion(String? playerId) {
    final player = players[playerId];
    return !recoveryPaused &&
        isStarted &&
        !isFinished &&
        player != null &&
        player.isConnected &&
        jeopardy?.currentTeamId != null &&
        participantId(player) == jeopardy?.currentTeamId;
  }

  bool mayAnswerQuestion(String? playerId) =>
      !recoveryPaused &&
      (round.buzzerOpenForAll ||
          (jeopardy?.mayAnswer(participantId(players[playerId])) ?? true));

  /// How long the round stays open beyond its time limit: the longest extra
  /// time of a team that may answer now. In a steal round the picking team's
  /// joker counts no more.
  Duration get roundExtraTime {
    final jokers = this.jokers;
    if (jokers == null) return Duration.zero;
    var longest = Duration.zero;
    for (final play in jokers.plays) {
      if (!round.buzzerOpenForAll &&
          !(jeopardy?.mayAnswer(play.teamId) ?? true)) {
        continue;
      }
      final extra = jokers.extraTimeFor(play.teamId);
      if (extra > longest) longest = extra;
    }
    return longest;
  }

  /// Configured teams, keyed by id.
  final Map<String, Team> teams;

  /// Current score board.
  final ScoreState scores;

  /// The round on stage.
  final RoundState round;

  /// All questions of the session; empty in player facing snapshots.
  final List<Question> questionBank;

  final int totalQuestionCount;

  /// Questions that were already revealed.
  final Set<String> completedQuestionIds;

  /// Board bookkeeping when the session plays a Jeopardy quiz, else `null`.
  final JeopardyState? jeopardy;

  final PokerState? poker;

  /// Lives of a knock-out session (schema 21), else `null`. Public.
  final KnockoutState? knockout;

  /// Live state of a Meme-Party (#116); guests get [MemeState.forGuests],
  /// each player [MemeState.personalizedFor].
  final MemeState? meme;

  /// Jokers of the session, `null` when the quiz has none. Public: every
  /// guest may see which jokers are left and who played one.
  final JokerState? jokers;

  /// Interstitial slides of the quiz (host only, like [questionBank]).
  final List<InfoSlide> slides;

  /// Logo, colours and font of the quiz (#97). Public: guests get it with
  /// the logo as a reference only ([QuizDesign.forGuests]).
  final QuizDesign design;

  /// The slide on the TV and the player devices, `null` when none is shown.
  /// It is shown while no question is running (or one is revealed).
  final InfoSlide? activeSlide;

  /// Slides the host already showed.
  final Set<String> shownSlideIds;

  /// Whether guests see [activeSlide] instead of the round on stage. In
  /// the category phase of Pokerchips the slide of the category belongs to
  /// that phase instead (guests have no question then).
  bool get showsSlide =>
      activeSlide != null &&
      !(poker?.questionHidden ?? false) &&
      (round.question == null || round.status == RoundStatus.revealed);

  /// Scoring of a "Biggest Snowflake" session, else `null`. A static rule of
  /// the quiz, so it is the same for the host and the guests.
  final SnowflakeScoring? snowflake;

  /// What a wrong answer costs in this quiz (`QuizFormat.wrongPenalty`); a
  /// Jeopardy board has its own. Static and public.
  final WrongPenalty? wrongPenalty;

  /// Host setting: new rounds take their answers aloud (`RoundState.verbal`).
  /// Not part of the quiz, the host toggles it while playing.
  final bool verbalAnswers;

  /// Host setting: before every question the slide of its category is shown
  /// (`InfoSlide.category`); in Pokerchips the teams then bet on the category
  /// before the question is revealed. Questions without such a slide start
  /// as before.
  final bool categorySlides;

  /// When players may send live reactions (#106); host setting.
  final ReactionPolicy reactionPolicy;

  /// Whether the player chat (#112) is on; host setting.
  final bool chatEnabled;

  /// Whether the TV shows the latest chat messages; host setting.
  final bool chatOnTv;

  /// Whether every team has a chat of its own that stays open while
  /// questions run (#189); host setting.
  final bool teamChat;

  /// The reaction game of the lobby (#174), `null` while none runs; it ends
  /// with the start of the quiz. Public.
  final WarmupState? warmup;

  /// Whether players may show their own picture (#167); host setting, public.
  final bool allowAvatars;

  /// Whether the end of the game shows awards (#165); host setting, public.
  final bool showAwards;

  /// Thumbs for the played questions after the quiz (#173): question →
  /// player → up. Host only; a player learns the own ones (`PlayerAnswers`),
  /// reports and statistics only the counts.
  final Map<String, Map<String, bool>> questionRatings;

  /// Thumbs up and down for [questionId].
  ({int up, int down}) ratingsOf(String questionId) {
    final thumbs = questionRatings[questionId]?.values ?? const <bool>[];
    final up = thumbs.where((up) => up).length;
    return (up: up, down: thumbs.length - up);
  }

  /// The team whose chat [playerId] reads and writes, `null` without one:
  /// only in team games, and never in a Meme-Party. Server and players use
  /// this one rule.
  String? teamChatOf(String? playerId) {
    final teamId = players[playerId]?.teamId;
    return teamChat &&
            mode is TeamMode &&
            meme == null &&
            teams.containsKey(teamId)
        ? teamId
        : null;
  }

  /// Whether the TV plays its short sounds (question start, countdown,
  /// reveal, first buzz, winner); host setting, public in guest snapshots.
  final bool tvSounds;

  /// Whether the TV shows the light variant of the style (#188); host
  /// setting, public. A style or design with one brightness only keeps it.
  final bool tvLight;

  /// Whether the TV of an encrypted room shows the room code beside the
  /// invitation (#228); host setting for this room only, off again in the next
  /// one. Says nothing about the key: a TV draws the code from its own
  /// (`RoomKeys`).
  final bool tvRoomCode;

  /// The colour vision mode of the TV (#163); host setting, public. Player
  /// devices have their own.
  final ColorVision tvColorVision;

  /// The style of a quiz on the guests' devices (#149): host setting, not
  /// part of the quiz, public in guest snapshots. A Meme-Party has its own
  /// ([MemeState.style]); see [sessionStyle].
  final LookStyle lookStyle;

  /// The style the host set for this session: the party's in a Meme-Party,
  /// [lookStyle] otherwise. TVs follow it; devices may pick their own.
  LookStyle get sessionStyle => meme?.style ?? lookStyle;

  /// The overall standing of the lobby's earlier games (#141, #143); empty
  /// in the first game. Public.
  final LobbyTotals lobbyTotals;

  /// Players the host muted in the chat (host only).
  final Set<String> mutedPlayerIds;

  /// Whether players are busy with the question: answers or a buzzer open,
  /// the poker betting, or a Jeopardy pick or Daily Double wager waiting.
  bool get playersBusy =>
      round.status.acceptsInput ||
      (poker?.betting ?? false) ||
      jeopardy?.pendingPickQuestionId != null ||
      jeopardy?.pendingDailyDoubleId != null;

  /// Whether reactions are accepted right now (#106).
  bool get reactionsOpen =>
      !recoveryPaused &&
      switch (reactionPolicy) {
        ReactionPolicy.off => false,
        ReactionPolicy.betweenQuestions => !playersBusy,
        ReactionPolicy.always => true,
      };

  /// Whether chat messages are accepted right now (#112): only while
  /// players have nothing to do. Server and players use this one rule.
  bool get chatOpen => chatEnabled && !recoveryPaused && !playersBusy;

  /// Host setting (#78): whether team members may rename their team. The
  /// host may always rename.
  final bool allowTeamRename;

  /// Host setting (#78): whether players may create a team when they join.
  /// The host may always create teams.
  final bool allowTeamCreation;

  /// Renamed, created, removed and merged teams and renamed players, oldest
  /// first. Host-only; the final protocol lists it.
  final List<RosterChange> rosterLog;

  /// The final name of team [id]: its current name, or the last one it had
  /// before it was removed or merged away (`rosterLog`).
  String? finalTeamName(String? id) {
    if (id == null) return null;
    if (teams[id] case final team?) return team.name;
    for (final change in rosterLog.reversed) {
      if (change.subjectId != id) continue;
      return switch (change.kind) {
        RosterChangeKind.teamRemoved ||
        RosterChangeKind.teamsMerged => change.before,
        RosterChangeKind.teamRenamed ||
        RosterChangeKind.teamCreated => change.after,
        RosterChangeKind.playerRenamed ||
        RosterChangeKind.teamsDrawn ||
        RosterChangeKind.teamRecolored => null,
      };
    }
    return null;
  }

  /// Least time between two renames of a team by its members.
  static const teamRenameInterval = Duration(seconds: 30);

  /// Why the members of [teamId] may not rename it at [nowMicros], or `null`
  /// when they may. The engine and the server ask the same question.
  TeamRenameBlock? teamRenameBlock(String teamId, int nowMicros) {
    if (!allowTeamRename) return TeamRenameBlock.disabled;
    if (round.status == RoundStatus.acceptingAnswers) {
      return TeamRenameBlock.answersOpen;
    }
    final last = rosterLog.lastWhere(
      (change) => change.isPlayerRenameOf(teamId),
      orElse: () => const RosterChange(
        kind: RosterChangeKind.teamRenamed,
        atHostMicros: -1,
        subjectId: '',
      ),
    );
    if (last.atHostMicros >= 0 &&
        nowMicros - last.atHostMicros < teamRenameInterval.inMicroseconds) {
      return TeamRenameBlock.tooSoon;
    }
    return null;
  }

  /// The slide that introduces the category of [question], if any.
  InfoSlide? categorySlideFor(Question? question) =>
      categorySlideOf(slides, question?.category);

  /// Whether every team gives one answer together in the round on stage, the
  /// last one its members sent. Biggest Snowflake compares each player, and a
  /// buzzer is pressed by one person.
  bool get sharesTeamAnswers =>
      mode is TeamMode &&
      snowflake == null &&
      round.question is! BuzzerQuestion;

  /// The team [playerId] answers with, `null` when they answer alone.
  String? sharedAnswerTeamOf(String? playerId) =>
      sharesTeamAnswers ? players[playerId]?.teamId : null;

  /// Who is expected to answer the round on stage: one entry per team when
  /// teams share their answer (and in Pokerchips, the teams with a stake or
  /// without chips), otherwise one per player who may answer. Disconnected
  /// players are waited for until the host removes them (#225).
  Set<({String id, bool team})> get expectedAnswerers {
    if (poker case final poker?) {
      return {
        for (final id in teams.keys)
          if ((poker.wagers[id] ?? 0) > 0 || (poker.chips[id] ?? 0) == 0)
            (id: id, team: true),
      };
    }
    return {
      for (final player in players.values)
        if (round.buzzerOpenForAll ||
            (jeopardy?.mayAnswer(participantId(player)) ?? true))
          if (sharedAnswerTeamOf(player.id) case final teamId?)
            (id: teamId, team: true)
          else
            (id: player.id, team: false),
    };
  }

  /// Whether [answerer] (from [expectedAnswerers]) answered the round.
  bool hasAnswered(({String id, bool team}) answerer) => answerer.team
      ? teamAnswerOf(answerer.id) != null
      : round.answers.containsKey(answerer.id);

  /// How many answered out of how many expected; [teams] when every team
  /// counts as one answer (`sharesTeamAnswers`).
  ({int answered, int expected, bool teams}) get answerProgress {
    final expected = expectedAnswerers;
    return (
      answered: round.answerCount,
      expected: expected.length,
      teams: expected.isNotEmpty && expected.every((e) => e.team),
    );
  }

  /// The answer that counts for [teamId], if it gave one.
  AnswerSubmission? teamAnswerOf(String? teamId) {
    if (teamId == null) return null;
    for (final answer in round.answers.values) {
      if (players[answer.playerId]?.teamId == teamId) return answer;
    }
    return null;
  }

  /// Whether the host may record a verbal verdict for [playerId] in the
  /// round on stage, also when the player did not submit anything.
  bool mayJudgeVerbally(String playerId) {
    final player = players[playerId];
    if (player == null || !round.verbal || !round.manualGrading) return false;
    if (round.status != RoundStatus.acceptingAnswers &&
        round.status != RoundStatus.locked) {
      return false;
    }
    if (round.answers.containsKey(playerId)) return true;
    if (jeopardy case final board?
        when !round.buzzerOpenForAll &&
            !board.mayAnswer(participantId(player))) {
      return false;
    }
    if (poker case final poker?) {
      final teamId = player.teamId;
      if (poker.betting || teamId == null) return false;
      if ((poker.wagers[teamId] ?? 0) < 1 && (poker.chips[teamId] ?? 0) > 0) {
        return false;
      }
      if (poker.settledTeamIds.contains(teamId)) return false;
    }
    // A team gives one answer: one team mate at most.
    return teamAnswerOf(sharedAnswerTeamOf(playerId)) == null;
  }

  /// Whether hints lower the points. Poker has chips instead of points, so
  /// hints are always free there.
  bool get hintsCostPoints => poker == null;

  /// Most points a correct answer given now can still earn, after the hints
  /// on stage; `null` without a question or in poker.
  int? get reachablePoints {
    final question = round.question;
    if (question == null || !hintsCostPoints) return null;
    final full =
        jeopardy?.activePoints ??
        question.scoringRule
            .evaluate(
              ScoringContext(
                isCorrect: true,
                elapsed: Duration.zero,
                timeLimit: question.timeLimit,
                rank: round.resolvedAttempts,
              ),
            )
            .points;
    return applyHintDeduction(ScoreDelta(full), round.hintDeduction).points;
  }

  /// Whether the host may show or take back hints of the question on stage.
  bool get mayChangeHints =>
      !recoveryPaused &&
      !isFinished &&
      !(poker?.betting ?? false) &&
      round.question != null &&
      (round.status == RoundStatus.acceptingAnswers ||
          round.status == RoundStatus.locked);

  /// Whether the host may take back the hint shown last. A buzzer answer that
  /// was already judged correct keeps its points, so it locks the hints.
  bool get mayTakeBackHint =>
      mayChangeHints &&
      round.shownHintCount > 0 &&
      !round.buzzerVerdicts.values.contains(1);

  /// Answers of the participant whose turn it is, e.g. the picking team on
  /// a Jeopardy board. Everybody may see them as soon as they are given.
  ///
  /// Empty when everybody answers at the same time (that would let the
  /// others copy), in a steal round, and in formats that keep the answers
  /// secret until the end (Biggest Snowflake, poker).
  List<AnswerSubmission> get onTurnAnswers {
    final board = jeopardy;
    final turn = board?.currentTeamId;
    if (board == null ||
        turn == null ||
        !board.hasActiveQuestion ||
        board.isStealRound ||
        // The turn passes on with the reveal.
        round.status == RoundStatus.revealed ||
        round.buzzerOpenForAll ||
        snowflake != null ||
        poker != null) {
      return const [];
    }
    return [
      for (final answer in round.answers.values)
        if (participantId(players[answer.playerId]) == turn) answer,
    ];
  }

  /// Host wall clock at the moment the snapshot was produced.
  ///
  /// Clients use it as a coarse freshness check and as a fallback when their
  /// own sync handshake has not completed yet.
  final int hostTimeMicros;
  final bool tvMediaPaused;
  final int tvMediaRevision;
  final int tvMediaCommandRevision;

  /// The last jump of the host in a medium; the TV follows it. Public.
  final TvMediaSeek? tvMediaSeek;
  final int allAnswersRevision;
  final bool isFinished;
  final bool isStarted;

  /// Timing of guest-visible results for a standard quiz.
  final SolutionRevealMode revealMode;

  /// Completed rounds retained for the final solution overview.
  final List<RoundState> roundHistory;
  final bool recoveryPaused;
  final List<ManualCorrection> corrections;
  final List<ReportRound> reportRounds;

  /// Number of questions played up to and including the record [until] (all of
  /// them by default). A released buzzer and a steal go on with the same
  /// question, although each has a record of its own.
  int playedQuestions({int? until}) {
    var count = 0;
    for (var i = 0; i <= (until ?? reportRounds.length - 1); i++) {
      final previous = i == 0 ? null : reportRounds[i - 1].round;
      final goesOn =
          previous != null &&
          previous.question?.id == reportRounds[i].round.question?.id &&
          previous.status != RoundStatus.revealed;
      if (!goesOn) count++;
    }
    return count;
  }

  /// Protocol of the finished game; only set in guest snapshots once the
  /// game is finished (see `guestSnapshotOf`). The host state never holds it.
  final GameProtocol? protocol;

  /// Whether every question of the bank (or of the board) has been played.
  /// The game then waits for the host to finish it (`FinishQuizEvent`).
  bool get allQuestionsPlayed =>
      questionBank.isNotEmpty &&
      (jeopardy?.board.questionIds ?? questionBank.map((q) => q.id)).every(
        completedQuestionIds.contains,
      );

  /// Whether the game is played to its end. A Meme-Party ends with its last
  /// round and keeps its own final views, without [isFinished].
  bool get isOver => isFinished || meme?.phase == MemePhase.finished;

  /// Whether the host can end the game before every question is played
  /// (after a confirmation; a running round is cancelled without scoring).
  bool get canFinishEarly => isStarted && !isFinished && !recoveryPaused;

  /// Whether the host can finish the game now: every question is played and
  /// no round is running.
  bool get canFinish =>
      !isFinished &&
      !recoveryPaused &&
      allQuestionsPlayed &&
      (round.status == RoundStatus.idle ||
          round.status == RoundStatus.revealed);

  /// Whether guests must not yet receive solutions, verdicts or standings.
  bool get resultsHidden =>
      revealMode == SolutionRevealMode.atEnd && !isFinished;

  /// Whether the final solution overview is available to players and TVs.
  bool get showFinalReview =>
      revealMode == SolutionRevealMode.atEnd &&
      isFinished &&
      roundHistory.isNotEmpty;

  Map<String, String> get questionWinners {
    final winners = <String, Set<String>>{};
    final netPoints = <String, Map<String, int>>{};
    for (final entry in scores.history) {
      final totals = netPoints[entry.questionId] ??= {};
      totals[entry.playerId] = (totals[entry.playerId] ?? 0) + entry.points;
    }
    for (final question in netPoints.entries) {
      if (!completedQuestionIds.contains(question.key)) continue;
      for (final entry in question.value.entries) {
        if (entry.value <= 0) continue;
        final player = players[entry.key];
        final name =
            (mode is TeamMode ? teams[player?.teamId]?.name : null) ??
            player?.name ??
            entry.key;
        (winners[question.key] ??= {}).add(name);
      }
    }
    return winners.map((id, names) => MapEntry(id, names.join(", ")));
  }

  /// Players with an open socket.
  List<Player> get connectedPlayers => players.values
      .where((player) => player.isConnected)
      .toList(growable: false);

  /// The player that currently holds the floor.
  Player? get activePlayer {
    final id = round.activePlayerId;
    return id == null ? null : players[id];
  }

  /// Team of [activePlayer], if the session runs in team mode.
  Team? get activeTeam {
    final teamId = activePlayer?.teamId;
    return teamId == null ? null : teams[teamId];
  }

  /// Team totals derived from the player totals. In Pokerchips the chips a
  /// team owns, a stake that is still reserved included: standings never
  /// move while teams bet, and a hidden stake (#81) cannot be read from them.
  Map<String, int> get teamScores => switch (poker) {
    final poker? => {for (final id in poker.chips.keys) id: poker.ownedBy(id)},
    null => scores.teamTotals(players.values),
  };

  /// Points [playerId] competes with: those of the team, else the own ones.
  int competingScoreOf(String playerId) {
    final teamId = mode is TeamMode ? players[playerId]?.teamId : null;
    return teamId == null ? scores.scoreOf(playerId) : teamScores[teamId] ?? 0;
  }

  /// Returns the question with [id], or `null` when it is not in the bank.
  Question? questionById(String id) {
    for (final question in questionBank) {
      if (question.id == id) return question;
    }
    return null;
  }

  /// The first question that has not been revealed yet.
  Question? get nextPendingQuestion {
    for (final question in questionBank) {
      if (!completedQuestionIds.contains(question.id)) return question;
    }
    return null;
  }

  /// Whether [other] differs in nothing but the measured clocks of the
  /// players: those show on the host only and are not kept for a resume, so
  /// they are no reason to save or to tell the room (#216). `false` for the
  /// very same players, whatever else changed.
  bool sameButClocks(GameState other) {
    if (identical(players, other.players) ||
        players.length != other.players.length) {
      return false;
    }
    final theirs = other.players.entries.iterator;
    for (final MapEntry(:key, :value) in players.entries) {
      theirs.moveNext();
      if (key != theirs.current.key) return false;
      final player = theirs.current.value;
      if (!identical(value, player) &&
          value.withoutClock() != player.withoutClock()) {
        return false;
      }
    }
    return copyWith(
          players: other.players,
          hostTimeMicros: other.hostTimeMicros,
        ) ==
        other;
  }

  /// Returns a copy that is safe to hand to a player client.
  ///
  /// Always strips the upcoming bank and host notes. In deferred mode, also
  /// withholds solutions, verdicts, standings and archived rounds until the
  /// quiz is finished; otherwise each round reveals its solution immediately.
  GameState redactedForPlayers({bool includeMediaData = false}) {
    final question = round.question;
    final keepSolution = round.status == RoundStatus.revealed && !resultsHidden;
    // Nobody may copy what the others answered; each player learns the own
    // answers separately (`PlayerAnswers`). Only a single player whose turn it
    // is answers in public.
    final hideAnswers = !keepSolution;
    final publicAnswers = !hideAnswers
        ? round.answers
        : sharesTeamAnswers || round.status == RoundStatus.revealed
        ? const <String, AnswerSubmission>{}
        : {for (final answer in onTurnAnswers) answer.playerId: answer};
    return copyWith(
      players: {
        for (final MapEntry(:key, :value) in players.entries)
          key: value.withoutClock(),
      },
      corrections: const [],
      rosterLog: const [],
      mutedPlayerIds: const {},
      questionRatings: const {},
      reportRounds: const [],
      questionBank: const [],
      slides: const [],
      design: design.forGuests(),
      meme: meme?.forGuests(),
      activeSlide: activeSlide?.forWire(includeMediaData: includeMediaData),
      totalQuestionCount: questionBank.isEmpty
          ? totalQuestionCount
          : questionBank.length,
      jeopardy: jeopardy?.redacted(),
      poker: pokerForGuests(),
      jokers: jokers?.forGuests(),
      scores: resultsHidden
          ? const ScoreState()
          : scores.forGuests(
              questionId: question?.id,
              complete: isFinished || showFinalReview,
            ),
      roundHistory: showFinalReview
          ? [
              for (final completed in roundHistory)
                completed.copyWith(
                  replacedAnswers: const [],
                  question: completed.question?.forWire(
                    reveal: true,
                    includeMediaData: includeMediaData,
                    visibleHints: completed.shownHintCount,
                  ),
                ),
            ]
          : const [],
      round: round.copyWith(
        status: resultsHidden && round.status == RoundStatus.revealed
            ? RoundStatus.locked
            : round.status,
        // In the category phase of a poker question guests only learn the
        // category (`PokerState.category`), not the question itself.
        question: (poker?.questionHidden ?? false)
            ? null
            : question?.forWire(
                reveal: keepSolution,
                includeMediaData: includeMediaData,
                visibleHints: round.shownHintCount,
              ),
        answers: publicAnswers,
        replacedAnswers: const [],
        adoptedPlayerIds: hideAnswers ? const {} : round.adoptedPlayerIds,
        hiddenAnswerCount: round.answers.length - publicAnswers.length,
        release: round.release?.forGuests(),
        acceptedElapsedMicros: hideAnswers
            ? const {}
            : round.acceptedElapsedMicros,
        answerVerdicts: keepSolution ? round.answerVerdicts : const {},
        // The gallery of a creative task shows no authors and no votes
        // before the reveal (#101).
        gallery: keepSolution
            ? round.gallery
            : [for (final entry in round.gallery) entry.anonymous()],
        votes: keepSolution ? round.votes : const {},
        revealStages: [
          for (final stage in round.revealStages)
            includeMediaData
                ? stage
                : MediaAsset(
                    id: stage.id,
                    mimeType: stage.mimeType,
                    sentAspectRatio: stage.aspectRatio,
                  ),
        ],
        buzzerVerdicts: resultsHidden ? const {} : round.buzzerVerdicts,
        buzzerAnswerCorrect: resultsHidden ? false : round.buzzerAnswerCorrect,
      ),
    );
  }

  /// The poker state a guest of [viewerTeamId] may receive (`null`: TV and
  /// everybody else): stakes of other teams stay hidden as long as
  /// [PokerState.stakeVisibility] says so (#81).
  PokerState? pokerForGuests([String? viewerTeamId]) =>
      (resultsHidden ? poker?.copyWith(eliminations: const {}) : poker)
          ?.forGuests(
            viewerTeamId: viewerTeamId,
            // A team that aimed a joker at another one learns the stake it
            // forced on it (#81).
            alsoVisible: {
              if (viewerTeamId != null)
                for (final play in jokers?.plays ?? const <JokerPlay>[])
                  if (play.teamId == viewerTeamId) ?play.targetTeamId,
            },
            resolved: round.status == RoundStatus.revealed && !resultsHidden,
          );

  /// [guest] (a public guest snapshot of this state) with the poker view of
  /// [playerId]'s team, which sees its own stake.
  GameState personalizedFor(GameState guest, String? playerId) {
    if (meme case final meme? when playerId != null) {
      guest = guest.copyWith(meme: meme.personalizedFor(playerId));
    }
    final teamId = players[playerId]?.teamId;
    if (teamId == null || (poker == null && jokers == null)) return guest;
    return guest.copyWith(
      poker: poker == null ? guest.poker : pokerForGuests(teamId),
      jokers: jokers == null ? guest.jokers : jokers!.forGuests(teamId),
    );
  }

  /// The fields of [toJson] that [personalizedFor] may change; all others are
  /// the same for every guest, so the hub encodes them once.
  JsonMap personalFieldsToJson() => {
    'poker': poker?.toJson(),
    if (meme != null) 'meme': meme!.toJson(),
    if (jokers != null) 'jokers': jokers!.toJson(),
  };

  /// The game as a co-host sees it (#98): everything the host sees, but
  /// without media bytes (the co-host loads media like a player, if at all).
  /// Only for the authorised co-host connection.
  GameState coHostView() => GameState.fromJson(MediaAsset.withoutData(toJson));

  /// Number of the played question after which participant [id] went out
  /// (poker without chips, knock-out without lives; 0 = unknown), `null`
  /// while it is in the game.
  int? eliminatedAt(String id) =>
      poker?.eliminations[id] ??
      switch (knockout) {
        final knockout? when knockout.isOut(id) =>
          knockout.eliminations[id] ?? 0,
        _ => null,
      };

  /// Why [teamId] cannot play [joker], a joker played while the answers are
  /// open (standard and Jeopardy, schema 20), right now; `null` when it can.
  ///
  /// Shared by the engine and the joker buttons of host and players. On a
  /// guest snapshot the answers of the team may be hidden; the engine checks
  /// again with the full state.
  String? answeringJokerProblem(Joker joker, String teamId) {
    final question = round.question;
    if (!joker.playedWhileAnswering ||
        poker != null ||
        question == null ||
        recoveryPaused ||
        !round.status.acceptsInput) {
      return 'Dieser Joker geht nur, solange die Antworten offen sind.';
    }
    if (jeopardy case final board? when board.activeIsDailyDouble) {
      return 'Bei einem Daily Double gibt es keine Joker.';
    }
    if (jeopardy case final board?
        when !round.buzzerOpenForAll && !board.mayAnswer(teamId)) {
      return 'Das Team ist bei dieser Frage gerade nicht dran.';
    }
    bool ofTeam(String playerId) => players[playerId]?.teamId == teamId;
    if (round.answers.values.any((answer) => ofTeam(answer.playerId)) ||
        round.buzzerQueue.any((press) => ofTeam(press.playerId))) {
      return 'Das Team hat schon geantwortet.';
    }
    return switch (joker) {
      ReduceOptionsJoker() when !question.reducible =>
        'Diese Frage lässt sich nicht reduzieren.',
      ExtraTimeJoker() when !question.hasTimeLimit || question.softTimeLimit =>
        'Zusatzzeit geht nur bei Fragen mit festem Zeitlimit.',
      ExtraTimeJoker()
          when (round.timerStartedAtHostMicros == null ||
              round.timerElapsedAt(hostTimeMicros) >= question.timeLimit) =>
        'Die Zeit ist schon abgelaufen.',
      AudienceJoker() when !question.supportsUniqueness =>
        'Bei dieser Frage gibt es keine Verteilung der Antworten.',
      _ => null,
    };
  }

  /// Returns a copy with the given fields replaced.
  GameState copyWith({
    GameMode? mode,
    Map<String, Player>? players,
    List<String>? playerOrder,
    Map<String, Team>? teams,
    ScoreState? scores,
    RoundState? round,
    List<Question>? questionBank,
    int? totalQuestionCount,
    Set<String>? completedQuestionIds,
    Object? jeopardy = _unset,
    Object? poker = _unset,
    Object? knockout = _unset,
    Object? meme = _unset,
    Object? jokers = _unset,
    List<InfoSlide>? slides,
    QuizDesign? design,
    Object? activeSlide = _unset,
    Set<String>? shownSlideIds,
    Object? hostTimeMicros = _unset,
    bool? tvMediaPaused,
    int? tvMediaRevision,
    int? tvMediaCommandRevision,
    Object? tvMediaSeek = _unset,
    int? allAnswersRevision,
    bool? isFinished,
    bool? isStarted,
    SolutionRevealMode? revealMode,
    List<RoundState>? roundHistory,
    bool? recoveryPaused,
    List<ManualCorrection>? corrections,
    List<ReportRound>? reportRounds,
    Object? protocol = _unset,
    bool? verbalAnswers,
    bool? categorySlides,
    ReactionPolicy? reactionPolicy,
    bool? chatEnabled,
    bool? chatOnTv,
    bool? teamChat,
    bool? showAwards,
    bool? allowAvatars,
    Object? warmup = _unset,
    Map<String, Map<String, bool>>? questionRatings,
    bool? tvSounds,
    bool? tvLight,
    bool? tvRoomCode,
    ColorVision? tvColorVision,
    LookStyle? lookStyle,
    LobbyTotals? lobbyTotals,
    Set<String>? mutedPlayerIds,
    bool? allowTeamRename,
    bool? allowTeamCreation,
    List<RosterChange>? rosterLog,
  }) => GameState(
    snowflake: snowflake,
    wrongPenalty: wrongPenalty,
    verbalAnswers: verbalAnswers ?? this.verbalAnswers,
    categorySlides: categorySlides ?? this.categorySlides,
    reactionPolicy: reactionPolicy ?? this.reactionPolicy,
    chatEnabled: chatEnabled ?? this.chatEnabled,
    chatOnTv: chatOnTv ?? this.chatOnTv,
    teamChat: teamChat ?? this.teamChat,
    showAwards: showAwards ?? this.showAwards,
    allowAvatars: allowAvatars ?? this.allowAvatars,
    warmup: identical(warmup, _unset) ? this.warmup : warmup as WarmupState?,
    questionRatings: questionRatings ?? this.questionRatings,
    tvSounds: tvSounds ?? this.tvSounds,
    tvLight: tvLight ?? this.tvLight,
    tvRoomCode: tvRoomCode ?? this.tvRoomCode,
    tvColorVision: tvColorVision ?? this.tvColorVision,
    lookStyle: lookStyle ?? this.lookStyle,
    lobbyTotals: lobbyTotals ?? this.lobbyTotals,
    mutedPlayerIds: mutedPlayerIds ?? this.mutedPlayerIds,
    allowTeamRename: allowTeamRename ?? this.allowTeamRename,
    allowTeamCreation: allowTeamCreation ?? this.allowTeamCreation,
    rosterLog: rosterLog ?? this.rosterLog,
    protocol: identical(protocol, _unset)
        ? this.protocol
        : protocol as GameProtocol?,
    mode: mode ?? this.mode,
    players: players ?? this.players,
    playerOrder: playerOrder ?? this.playerOrder,
    teams: teams ?? this.teams,
    scores: scores ?? this.scores,
    round: round ?? this.round,
    questionBank: questionBank ?? this.questionBank,
    totalQuestionCount: totalQuestionCount ?? this.totalQuestionCount,
    completedQuestionIds: completedQuestionIds ?? this.completedQuestionIds,
    jeopardy: identical(jeopardy, _unset)
        ? this.jeopardy
        : jeopardy as JeopardyState?,
    poker: identical(poker, _unset) ? this.poker : poker as PokerState?,
    knockout: identical(knockout, _unset)
        ? this.knockout
        : knockout as KnockoutState?,
    meme: identical(meme, _unset) ? this.meme : meme as MemeState?,
    jokers: identical(jokers, _unset) ? this.jokers : jokers as JokerState?,
    slides: slides ?? this.slides,
    design: design ?? this.design,
    activeSlide: identical(activeSlide, _unset)
        ? this.activeSlide
        : activeSlide as InfoSlide?,
    shownSlideIds: shownSlideIds ?? this.shownSlideIds,
    tvMediaPaused: tvMediaPaused ?? this.tvMediaPaused,
    tvMediaRevision: tvMediaRevision ?? this.tvMediaRevision,
    tvMediaCommandRevision:
        tvMediaCommandRevision ?? this.tvMediaCommandRevision,
    tvMediaSeek: identical(tvMediaSeek, _unset)
        ? this.tvMediaSeek
        : tvMediaSeek as TvMediaSeek?,
    allAnswersRevision: allAnswersRevision ?? this.allAnswersRevision,
    isFinished: isFinished ?? this.isFinished,
    isStarted: isStarted ?? this.isStarted,
    revealMode: revealMode ?? this.revealMode,
    roundHistory: roundHistory ?? this.roundHistory,
    recoveryPaused: recoveryPaused ?? this.recoveryPaused,
    corrections: corrections ?? this.corrections,
    reportRounds: reportRounds ?? this.reportRounds,
    hostTimeMicros: identical(hostTimeMicros, _unset)
        ? this.hostTimeMicros
        : hostTimeMicros as int,
  );

  /// Serializes the snapshot.
  JsonMap toJson() => {
    'mode': mode.toJson(),
    'players': players.map((key, value) => MapEntry(key, value.toJson())),
    'playerOrder': playerOrder,
    'teams': teams.map((key, value) => MapEntry(key, value.toJson())),
    'scores': scores.toJson(),
    'round': round.toJson(),
    'questionBank': questionBank
        .map((question) => question.toJson())
        .toList(growable: false),
    'totalQuestionCount': totalQuestionCount,
    'completedQuestionIds': completedQuestionIds.toList(growable: false),
    'jeopardy': jeopardy?.toJson(),
    'poker': poker?.toJson(),
    if (knockout != null) 'knockout': knockout!.toJson(),
    if (meme != null) 'meme': meme!.toJson(),
    if (jokers != null) 'jokers': jokers!.toJson(),
    if (slides.isNotEmpty)
      'slides': slides.map((slide) => slide.toJson()).toList(growable: false),
    if (!design.isDefault) 'design': design.toJson(),
    if (activeSlide != null) 'activeSlide': activeSlide!.toJson(),
    if (shownSlideIds.isNotEmpty) 'shownSlideIds': shownSlideIds.toList(),
    // Only written when set: saved games of older versions stay complete.
    if (snowflake != null) 'snowflake': snowflake!.name,
    if (wrongPenalty != null) 'wrongPenalty': wrongPenalty!.toJson(),
    if (verbalAnswers) 'verbalAnswers': true,
    if (categorySlides) 'categorySlides': true,
    if (reactionPolicy != ReactionPolicy.betweenQuestions)
      'reactionPolicy': reactionPolicy.name,
    if (!chatEnabled) 'chatEnabled': false,
    if (chatOnTv) 'chatOnTv': true,
    if (!teamChat) 'teamChat': false,
    if (!showAwards) 'showAwards': false,
    if (!allowAvatars) 'allowAvatars': false,
    'warmup': ?warmup?.toJson(),
    if (questionRatings.isNotEmpty) 'questionRatings': questionRatings,
    if (!tvSounds) 'tvSounds': false,
    if (tvLight) 'tvLight': true,
    if (tvRoomCode) 'tvRoomCode': true,
    if (tvColorVision != ColorVision.off) 'tvColorVision': tvColorVision.name,
    if (lookStyle != LookStyle.quizStandard) 'lookStyle': lookStyle.name,
    if (!lobbyTotals.isEmpty) 'lobbyTotals': lobbyTotals.toJson(),
    if (mutedPlayerIds.isNotEmpty) 'mutedPlayerIds': mutedPlayerIds.toList(),
    if (!allowTeamRename) 'allowTeamRename': false,
    if (!allowTeamCreation) 'allowTeamCreation': false,
    if (rosterLog.isNotEmpty)
      'rosterLog': rosterLog.map((change) => change.toJson()).toList(),
    'hostTimeMicros': hostTimeMicros,
    'tvMediaPaused': tvMediaPaused,
    'tvMediaRevision': tvMediaRevision,
    'tvMediaCommandRevision': tvMediaCommandRevision,
    if (tvMediaSeek != null) 'tvMediaSeek': tvMediaSeek!.toJson(),
    'allAnswersRevision': allAnswersRevision,
    'isFinished': isFinished,
    'isStarted': isStarted,
    'revealMode': revealMode.name,
    'roundHistory': roundHistory.map((round) => round.toJson()).toList(),
    'recoveryPaused': recoveryPaused,
    'corrections': corrections.map((entry) => entry.toJson()).toList(),
    'reportRounds': reportRounds.map((entry) => entry.toJson()).toList(),
    if (protocol != null) 'protocol': protocol!.toJson(),
  };

  @override
  List<Object?> get props => [
    mode,
    players,
    playerOrder,
    teams,
    scores,
    round,
    questionBank,
    totalQuestionCount,
    completedQuestionIds,
    jeopardy,
    poker,
    knockout,
    meme,
    jokers,
    slides,
    design,
    activeSlide,
    shownSlideIds,
    snowflake,
    wrongPenalty,
    verbalAnswers,
    categorySlides,
    reactionPolicy,
    chatEnabled,
    chatOnTv,
    teamChat,
    showAwards,
    allowAvatars,
    warmup,
    questionRatings,
    tvSounds,
    tvLight,
    tvRoomCode,
    tvColorVision,
    lookStyle,
    lobbyTotals,
    mutedPlayerIds,
    allowTeamRename,
    allowTeamCreation,
    rosterLog,
    hostTimeMicros,
    tvMediaPaused,
    tvMediaRevision,
    tvMediaCommandRevision,
    tvMediaSeek,
    allAnswersRevision,
    isFinished,
    isStarted,
    revealMode,
    roundHistory,
    recoveryPaused,
    corrections,
    reportRounds,
    protocol,
  ];
}

/// Why a team may not rename itself right now.
enum TeamRenameBlock {
  /// The host switched renaming off.
  disabled,

  /// Answers are open; names stay stable during a question.
  answersOpen,

  /// The team renamed itself less than [GameState.teamRenameInterval] ago.
  tooSoon;

  /// Error code sent to the player.
  String get code => switch (this) {
    disabled => 'renameDisabled',
    answersOpen => 'renameDuringAnswers',
    tooSoon => 'renameTooSoon',
  };

  /// Message shown to the player (German source text).
  String get message => switch (this) {
    disabled => 'Der Spielleiter hat das Umbenennen von Teams ausgeschaltet.',
    answersOpen =>
      'Während Antworten offen sind, kann das Team nicht umbenannt werden.',
    tooSoon => 'Euer Team wurde gerade erst umbenannt. Bitte kurz warten.',
  };
}

/// A jump of the host to [positionMicros] in the medium [mediaKey] (the
/// asset ID of an upload, `youtube:<id>` for a YouTube video). The TV seeks
/// whenever [revision] grows.
final class TvMediaSeek extends Equatable {
  const TvMediaSeek({
    required this.mediaKey,
    required this.positionMicros,
    required this.revision,
  });

  factory TvMediaSeek.fromJson(JsonMap json) => TvMediaSeek(
    mediaKey: json.readString('mediaKey'),
    positionMicros: json.readInt('positionMicros'),
    revision: json.readInt('revision'),
  );

  final String mediaKey;
  final int positionMicros;
  final int revision;

  Duration get position => Duration(microseconds: positionMicros);

  JsonMap toJson() => {
    'mediaKey': mediaKey,
    'positionMicros': positionMicros,
    'revision': revision,
  };

  @override
  List<Object?> get props => [mediaKey, positionMicros, revision];
}
