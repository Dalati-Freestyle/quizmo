/// The authoritative quiz state machine.
///
/// The engine is plain `package:bloc` — no Flutter, no `dart:io` — so the exact
/// same instance drives the host UI, an embedded server inside a mobile app, a
/// Docker container and the unit tests.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:bloc/bloc.dart';

import '../data/background.dart';
import '../models/models.dart';
import '../sync/clock.dart';
import 'media_preload_registry.dart';
import 'meme_party_rules.dart';
import 'meme_rules.dart';
import 'media_screens.dart';
import 'autopilot.dart';
import 'co_host.dart';
import 'creative_uploads.dart';
import 'picture_stages.dart';
import 'player_avatars.dart';
import 'social_feed.dart';
import 'quiz_engine_event.dart';
import 'quiz_engine_state.dart';
import 'scoring_rules.dart';
import 'session_access.dart';

export 'media_preload_registry.dart';
export 'media_screens.dart';
export 'quiz_engine_event.dart';
export 'quiz_engine_state.dart';
export 'social_feed.dart';
export 'autopilot.dart';
export 'co_host.dart';
export 'creative_uploads.dart';

part 'engine_drafts.dart';
part 'engine_roster.dart';
part 'engine_round.dart';
part 'engine_corrections.dart';
part 'engine_buzzer.dart';
part 'engine_release.dart';
part 'engine_duel.dart';
part 'engine_jeopardy.dart';
part 'engine_scoring.dart';
part 'engine_poker_jokers.dart';
part 'engine_knockout.dart';
part 'engine_picture_reveal.dart';
part 'engine_social.dart';
part 'engine_creative.dart';
part 'engine_meme.dart';
part 'engine_meme_finale.dart';
part 'engine_meme_guess.dart';
part 'engine_meme_reroll_bonus.dart';
part 'engine_meme_stream.dart';
part 'engine_warmup.dart';

/// Owns the session and turns [QuizEngineEvent]s into [QuizEngineState]s.
///
/// ## Buzzer fairness
///
/// The engine never locks the buzzer on the first packet it sees. Instead the
/// first press opens a short *grace window* ([buzzerGraceWindow]). Presses that
/// arrive inside that window are merged into the queue and the whole queue is
/// sorted by the latency adjusted host timestamp. Only then is the floor handed
/// out. That is what lets a player on a slow link win a race they actually won.
///
/// ## Jeopardy
///
/// When a [JeopardyBoard] is supplied the session plays the Jeopardy format.
/// Questions are still ordinary [Question]s of any kind; the engine only
///
/// * lets the quizmaster pick them from the board
///   ([SelectJeopardyCellEvent]), rotating the pick between the teams,
/// * replaces their scoring rule by the points of the row (or the wager of a
///   Daily Double), and
/// * restricts who may answer: the picking team first, and — if the board
///   allows stealing — the other teams after a miss.
class QuizEngineBloc extends Bloc<QuizEngineEvent, QuizEngineState> {
  /// The teams a game starts with: the lobby's when it goes on (#141).
  static Map<String, Team> _teamsOf(
    LobbyCarry? lobby,
    Map<String, Team> teams,
    GameMode mode,
    int? pokerStartingChips,
  ) =>
      lobby?.teamsFor(
        teams,
        teamQuiz:
            teams.isNotEmpty || mode is TeamMode || pokerStartingChips != null,
      ) ??
      teams;

  /// [game] with the people and the settings of the [lobby] it continues.
  static GameState _withLobby(GameState game, LobbyCarry? lobby) {
    if (lobby == null) return game;
    final players = lobby.playersFor(game.teams);
    var scores = game.scores;
    for (final id in players.keys) {
      scores = scores.withParticipant(id);
    }
    final withPeople = game.copyWith(players: players);
    final jeopardy = game.jeopardy;
    return withPeople.copyWith(
      players: players,
      playerOrder: players.keys.toList(),
      // Like joining: everybody has a score, a board knows who picks first.
      scores: scores,
      jeopardy: jeopardy != null && jeopardy.currentTeamId == null
          ? jeopardy.copyWith(
              currentTeamId: withPeople
                  .copyWith(playerOrder: players.keys.toList())
                  .selectionOrder
                  .firstOrNull,
            )
          : jeopardy,
      lobbyTotals: lobby.totals,
      chatEnabled: lobby.chatEnabled,
      chatOnTv: lobby.chatOnTv,
      teamChat: lobby.teamChat,
      showAwards: lobby.showAwards,
      allowAvatars: lobby.allowAvatars,
      reactionPolicy: lobby.reactionPolicy,
      tvSounds: lobby.tvSounds,
      tvLight: lobby.tvLight,
      tvRoomCode: lobby.tvRoomCode,
      tvColorVision: lobby.tvColorVision,
      lookStyle: lobby.lookStyle,
      allowTeamRename: lobby.allowTeamRename,
      allowTeamCreation: lobby.allowTeamCreation,
      mutedPlayerIds: lobby.mutedPlayerIds,
    );
  }

  /// Creates an engine seeded with [questionBank], [teams] and [mode]; with
  /// [lobby] it continues the lobby of an earlier game (#141, #143).
  QuizEngineBloc({
    List<Question> questionBank = const [],
    Map<String, Team> teams = const {},
    GameMode mode = const SoloMode(),
    JeopardyBoard? jeopardyBoard,
    int? pokerStartingChips,
    int pokerMinStake = 0,
    int? pokerMaxStake,
    List<Joker> jokers = const [],
    List<InfoSlide> slides = const [],
    QuizDesign design = QuizDesign.none,
    MemeState? meme,
    math.Random? random,
    SnowflakeScoring? snowflakeScoring,
    int? knockoutLives,
    WrongPenalty? wrongPenalty,
    SolutionRevealMode revealMode = SolutionRevealMode.afterEachQuestion,
    this.buzzerGraceWindow = const Duration(milliseconds: 350),
    this.autoContinueBuzzer = true,
    this.answerCountdown = Duration.zero,
    this.draftGrace = Duration.zero,
    this.expiryGrace = Duration.zero,
    this.duelWithin = Duration.zero,
    this.buzzerLead = Duration.zero,
    this.buzzerReadyTimeout = defaultBuzzerReadyTimeout,
    NowMicros now = steadyNowMicros,
    Timer Function(Duration, void Function()) createTimer = Timer.new,
    GameState? restoredGame,
    this.recoverySessionId,
    Map<String, String> resumeTokenHashes = const {},
    SessionAccessState accessState = const SessionAccessState(),
    LobbyCarry? lobby,
  }) : _now = now,
       access = SessionAccess(accessState),
       _createTimer = createTimer,
       resumeTokenHashes = {...resumeTokenHashes, ...?lobby?.resumeTokenHashes},
       recoveryPlayerIds = Set.of(
         restoredGame?.players.keys ?? const <String>[],
       ),
       _initialBank = questionBank,
       _memeRandom = random ?? math.Random(),
       _initialBoard = jeopardyBoard,
       _modeFollowsTeams =
           pokerStartingChips == null &&
           meme == null &&
           (restoredGame?.mode ?? mode) is SoloMode &&
           (restoredGame?.teams ?? teams).isEmpty,
       super(
         QuizEngineState(
           game:
               restoredGame ??
               _withLobby(
                 GameState(
                   questionBank: questionBank,
                   totalQuestionCount: questionBank.length,
                   teams: _teamsOf(lobby, teams, mode, pokerStartingChips),
                   mode: pokerStartingChips == null ? mode : const TeamMode(),
                   jeopardy: jeopardyBoard == null
                       ? null
                       : JeopardyState.start(
                           jeopardyBoard,
                           _teamsOf(
                             lobby,
                             teams,
                             mode,
                             pokerStartingChips,
                           ).keys,
                         ),
                   poker: pokerStartingChips == null
                       ? null
                       : PokerState.start(
                           pokerStartingChips,
                           _teamsOf(
                             lobby,
                             teams,
                             mode,
                             pokerStartingChips,
                           ).keys,
                           minStake: pokerMinStake,
                           maxStake: pokerMaxStake,
                         ),
                   snowflake: snowflakeScoring,
                   wrongPenalty: wrongPenalty,
                   knockout: knockoutLives == null
                       ? null
                       : KnockoutState(startingLives: knockoutLives),
                   jokers: jokers.isEmpty ? null : JokerState(jokers: jokers),
                   slides: slides,
                   design: design,
                   meme: meme,
                   hostTimeMicros: now(),
                   revealMode: revealMode,
                 ),
                 lobby,
               ),
         ),
       ) {
    if (restoredGame != null && !restoredGame.recoveryPaused) {
      throw ArgumentError('Restored games must be paused.');
    }
    on<ResumeRecoveredGameEvent>(_onResumeRecoveredGame);
    on<PauseForRecoveryEvent>((event, emit) {
      if (state.game.recoveryPaused) return;
      _graceTimer?.cancel();
      recoveryPlayerIds.addAll(state.game.players.keys);
      emit(
        _publish(
          state.game.copyWith(
            recoveryPaused: true,
            hostTimeMicros: _now(),
            tvMediaPaused: true,
          ),
          notice: 'Recovery paused. Confirm how to resume first.',
        ),
      );
    });
    on<RebindRecoveredPlayerEvent>((event, emit) {
      final game = state.game;
      final original = game.players[event.playerId];
      final temporary = game.players[event.temporaryPlayerId];
      final hash = this.resumeTokenHashes[event.temporaryPlayerId];
      if (!game.recoveryPaused ||
          original == null ||
          temporary == null ||
          original.isConnected ||
          !temporary.isConnected ||
          hash == null ||
          !recoveryPlayerIds.contains(original.id) ||
          recoveryPlayerIds.contains(temporary.id)) {
        emit(state.copyWith(notice: 'This participant cannot be reassigned.'));
        return;
      }
      this.resumeTokenHashes[original.id] = hash;
      identityTransfers[temporary.id] = original.id;
      final cleaned = _removePlayer(game, temporary.id);
      emit(
        _publish(
          cleaned.copyWith(
            players: {
              ...cleaned.players,
              original.id: original.copyWith(
                isConnected: true,
                clockOffsetMicros: temporary.clockOffsetMicros,
                roundTripMicros: temporary.roundTripMicros,
              ),
            },
          ),
        ),
      );
    });
    if (knockoutLives != null &&
        (knockoutLives < 1 ||
            knockoutLives > 99 ||
            jeopardyBoard != null ||
            pokerStartingChips != null ||
            snowflakeScoring != null)) {
      throw ArgumentError('Invalid knock-out configuration.');
    }
    on<AdjustLivesEvent>(_onAdjustLives);
    on<StartMemeRoundEvent>(_onStartMemeRound);
    on<RerollMemeEvent>(_onRerollMeme);
    on<SubmitMemeEvent>(_onSubmitMeme);
    on<CloseMemeWritingEvent>(_onCloseMemeWriting);
    on<RateMemeEvent>(_onRateMeme);
    on<NextMemeEvent>(_onNextMeme);
    on<SetMemeGuessEvent>(_onSetMemeGuess);
    on<SetMemeRerollBonusEvent>(_onSetMemeRerollBonus);
    on<GuessMemeAuthorEvent>(_onGuessMemeAuthor);
    on<MemeDeadlineEvent>(_onMemeDeadline);
    on<SetMemeFinaleEvent>(_onSetMemeFinale);
    on<NextMemeFinaleEvent>(_onNextMemeFinale);
    on<VoteMemeFinaleEvent>(_onVoteMemeFinale);
    on<SetMemeScoringEvent>(_onSetMemeScoring);
    on<SetMemeNoTimeLimitsEvent>(_onSetMemeNoTimeLimits);
    on<SetMemeManualVotingEvent>(_onSetMemeManualVoting);
    on<SetMemeDownloadLinkEvent>(_onSetMemeDownloadLink);
    on<SetMemeWeightsEvent>(_onSetMemeWeights);
    on<SetMemeStreamingEvent>(_onSetMemeStreaming);
    on<SetMemeRoundSettingsEvent>(_onSetMemeRoundSettings);
    on<SetMemeStyleEvent>(_onSetMemeStyle);
    on<SetMemeStyleShuffleEvent>(_onSetMemeStyleShuffle);
    on<RateMemeTemplateEvent>(_onRateMemeTemplate);
    on<ApplyMemeBoxesEvent>(_onApplyMemeBoxes);
    on<DismissMemeSuggestionEvent>(_onDismissMemeSuggestion);
    on<ReportMemeSetsEvent>(_onReportMemeSets);
    _registerSocial();
    _registerWarmup();
    _registerRelease();
    _registerDuel();
    _registerCreative();
    if (revealMode != SolutionRevealMode.afterEachQuestion &&
        (jeopardyBoard != null ||
            pokerStartingChips != null ||
            knockoutLives != null)) {
      throw ArgumentError(
        'Deferred reveal is only supported for standard quizzes.',
      );
    }
    on<StartGameEvent>((event, emit) {
      if (!state.game.isStarted) {
        emit(
          _publish(
            state.game.copyWith(isStarted: true),
            notice: 'Quiz gestartet.',
          ),
        );
      }
    });
    on<PlayerJoinedEvent>(_onPlayerJoined);
    on<RenameTeamEvent>(_onRenameTeam);
    on<PlayerLeftEvent>(_onPlayerLeft);
    on<KickPlayerEvent>(_onKickPlayer);
    on<MergePlayersEvent>(_onMergePlayers);
    on<ReopenBuzzerEvent>(_onReopenBuzzer);
    on<EndRoundEvent>(_onEndRound);
    on<TimeSyncEvent>(_onTimeSync);
    on<AssignTeamEvent>(_onAssignTeam);
    on<ChangeGameModeEvent>(_onChangeGameMode);
    on<StartRoundEvent>(_onStartRound);
    on<NextQuestionEvent>(_onNextQuestion);
    on<SubmitAnswerEvent>(_onSubmitAnswer);
    on<EndAnswerCountdownEvent>(_onEndAnswerCountdown);
    on<UpdateDraftEvent>(_onUpdateDraft);
    on<AdoptDraftsEvent>(_onAdoptDrafts);
    on<ConfirmGradesEvent>(_onConfirmGrades);
    on<BuzzerPressEvent>(_onBuzzerPress);
    on<LockBuzzerEvent>(_onLockBuzzer);
    on<JudgeBuzzerEvent>(_onJudgeBuzzer);
    on<JudgeAnswerEvent>(_onJudgeAnswer);
    on<SetVerbalAnswersEvent>(_onSetVerbalAnswers);
    on<SetCategorySlidesEvent>((event, emit) {
      final game = state.game;
      if (game.categorySlides == event.enabled) return;
      emit(
        _publish(
          game.copyWith(categorySlides: event.enabled),
          notice: event.enabled
              ? 'Vor jeder Frage erscheint die Folie ihrer Kategorie.'
              : 'Kategorie-Folien vor den Fragen aus.',
        ),
      );
    });
    on<SetTeamPolicyEvent>((event, emit) {
      final game = state.game;
      final rename = event.allowTeamRename ?? game.allowTeamRename;
      final creation = event.allowTeamCreation ?? game.allowTeamCreation;
      if (rename == game.allowTeamRename &&
          creation == game.allowTeamCreation) {
        return;
      }
      emit(
        _publish(
          game.copyWith(allowTeamRename: rename, allowTeamCreation: creation),
          notice: rename != game.allowTeamRename
              ? (rename
                    ? 'Teams dürfen ihren Namen ändern.'
                    : 'Teams dürfen ihren Namen nicht mehr ändern.')
              : (creation
                    ? 'Spieler dürfen neue Teams erstellen.'
                    : 'Spieler dürfen keine neuen Teams mehr erstellen.'),
        ),
      );
    });
    on<SetStakeVisibilityEvent>((event, emit) {
      final poker = state.game.poker;
      if (poker == null || poker.stakeVisibility == event.visibility) return;
      emit(
        _publish(
          state.game.copyWith(
            poker: poker.copyWith(stakeVisibility: event.visibility),
          ),
        ),
      );
    });
    on<RevealStakesEvent>((event, emit) {
      final poker = state.game.poker;
      if (poker == null || poker.stakesRevealed) return;
      emit(
        _publish(
          state.game.copyWith(poker: poker.copyWith(stakesRevealed: true)),
          notice: 'Einsätze aufgedeckt.',
        ),
      );
    });
    on<AdminRenameTeamEvent>(_onAdminRenameTeam);
    on<RecolorTeamEvent>(_onRecolorTeam);
    on<CreateTeamEvent>(_onCreateTeam);
    on<RemoveTeamEvent>(_onRemoveTeam);
    on<MergeTeamsEvent>(_onMergeTeams);
    on<DrawTeamsEvent>(_onDrawTeams);
    on<RenamePlayerEvent>(_onRenamePlayer);
    on<UndoRosterChangeEvent>(_onUndoRosterChange);
    on<CorrectScoreEvent>(_onCorrectScore);
    on<UndoCorrectionEvent>(_onUndoCorrection);
    on<RevealRoundEvent>(_onRevealRound);
    on<CloseRoundEvent>(_onCloseRound);
    on<SelectJeopardyCellEvent>(_onSelectJeopardyCell);
    on<ConfirmQuestionPickEvent>(_onConfirmQuestionPick);
    on<SetPlayerOrderEvent>((event, emit) {
      final game = state.game;
      if (!state.canStartRound ||
          game.jeopardy?.pendingPickQuestionId != null ||
          game.jeopardy?.pendingDailyDoubleId != null ||
          !isPermutation(event.playerIds, game.players.keys.toList())) {
        return;
      }
      final updated = game.copyWith(
        playerOrder: List.unmodifiable(event.playerIds),
      );
      emit(
        _publish(
          updated.copyWith(
            jeopardy: updated.jeopardy?.copyWith(
              currentTeamId: game.completedQuestionIds.isEmpty
                  ? updated.selectionOrder.firstOrNull
                  : updated.jeopardy?.currentTeamId,
            ),
          ),
        ),
      );
    });
    on<SetJeopardyOrderEvent>((event, emit) {
      final game = state.game;
      final jeopardy = game.jeopardy;
      if (jeopardy == null ||
          !state.canStartRound ||
          jeopardy.pendingDailyDoubleId != null ||
          jeopardy.pendingPickQuestionId != null) {
        return;
      }
      if (!isPermutation(event.teamIds, game.participantIds)) {
        return;
      }
      emit(
        _publish(
          game.copyWith(
            jeopardy: jeopardy.copyWith(
              turnOrder: List.unmodifiable(event.teamIds),
              currentTeamId: game.completedQuestionIds.isEmpty
                  ? event.teamIds.firstOrNull
                  : jeopardy.currentTeamId,
            ),
          ),
        ),
      );
    });
    on<ControlTvMediaEvent>((event, emit) {
      final game = state.game;
      if (game.round.question == null && !game.showsSlide) return;
      emit(
        _publish(
          game.copyWith(
            tvMediaPaused: event.action == TvMediaAction.pause,
            tvMediaCommandRevision: game.tvMediaCommandRevision + 1,
            tvMediaRevision:
                game.tvMediaRevision +
                (event.action == TvMediaAction.restart ? 1 : 0),
          ),
        ),
      );
    });
    on<SeekTvMediaEvent>((event, emit) {
      final game = state.game;
      if (game.round.question == null && !game.showsSlide) return;
      if (event.mediaKey.isEmpty || event.position.isNegative) return;
      emit(
        _publish(
          game.copyWith(
            tvMediaSeek: TvMediaSeek(
              mediaKey: event.mediaKey,
              positionMicros: event.position.inMicroseconds,
              revision: (game.tvMediaSeek?.revision ?? 0) + 1,
            ),
          ),
        ),
      );
    });
    on<ShowRevealMediaEvent>((event, emit) {
      final game = state.game;
      final round = game.round;
      final question = round.question;
      if (question == null ||
          round.status != RoundStatus.revealed ||
          question.media.isEmpty ||
          question.solutionMedia.isEmpty ||
          round.showsQuestionMedia == event.questionMedia) {
        return;
      }
      emit(
        _publish(
          game.copyWith(
            round: round.copyWith(showsQuestionMedia: event.questionMedia),
          ),
        ),
      );
    });
    on<PlaceDailyDoubleWagerEvent>(_onPlaceDailyDoubleWager);
    on<SetJeopardyTurnEvent>(_onSetJeopardyTurn);
    on<SetBoardAnswerersEvent>(_onSetBoardAnswerers);
    if (pokerStartingChips != null &&
        (pokerStartingChips < 1 ||
            pokerStartingChips > 1000000 ||
            pokerMinStake < 0 ||
            pokerMinStake > pokerStartingChips ||
            (pokerMaxStake != null &&
                (pokerMaxStake < 1 || pokerMaxStake < pokerMinStake)) ||
            jeopardyBoard != null)) {
      throw ArgumentError('Invalid poker configuration.');
    }
    on<PlacePokerWagerEvent>(_onPlacePokerWager);
    on<OpenPokerAnswersEvent>(_onOpenPokerAnswers);
    if (jokers.any(
      (joker) => switch (joker) {
        CreditJoker() || ForcedStakeJoker() => pokerStartingChips == null,
        DoublePointsJoker() ||
        ReduceOptionsJoker() ||
        ExtraTimeJoker() ||
        AudienceJoker() =>
          pokerStartingChips != null || snowflakeScoring != null,
      },
    )) {
      throw ArgumentError('These jokers do not fit this session format.');
    }
    on<UseJokerEvent>(_onUseJoker);
    on<ShowSlideEvent>((event, emit) {
      final game = state.game;
      final slide = game.slides
          .where((slide) => slide.id == event.slideId)
          .firstOrNull;
      final running =
          game.round.question != null &&
          game.round.status != RoundStatus.revealed;
      if (slide == null || running || game.isFinished || game.recoveryPaused) {
        emit(
          state.copyWith(
            notice: 'Zwischenfolien gehen nur zwischen den Fragen.',
          ),
        );
        return;
      }
      emit(
        _publish(
          game.copyWith(
            activeSlide: slide,
            shownSlideIds: {...game.shownSlideIds, slide.id},
          ),
        ),
      );
    });
    on<HideSlideEvent>((event, emit) {
      if (state.game.activeSlide == null) return;
      emit(_publish(state.game.copyWith(activeSlide: null)));
    });
    on<RevealPokerQuestionEvent>((event, emit) {
      final game = state.game;
      final poker = game.poker;
      if (poker == null || !poker.betting || !poker.questionHidden) return;
      emit(
        _publish(
          game.copyWith(
            poker: poker.copyWith(
              questionHidden: false,
              category: null,
              stakesBeforeReveal: false,
            ),
            activeSlide: null,
          ),
          notice: 'Frage aufgedeckt. Jetzt setzen.',
        ),
      );
    });
    on<RevokeJokerEvent>(_onRevokeJoker);
    on<ShowHintEvent>(_onShowHint);
    on<TakeBackHintEvent>(_onTakeBackHint);
    on<ResetGameEvent>(_onResetGame);
    on<FinishQuizEvent>((event, emit) {
      var game = state.game;
      if (!(event.early ? game.canFinishEarly : game.canFinish)) {
        emit(
          state.copyWith(notice: 'Das Quiz kann noch nicht beendet werden.'),
        );
        return;
      }
      _graceTimer?.cancel();
      _roundTimer?.cancel();
      if (event.early) game = _cancelRunningRound(game);
      emit(_publish(game.copyWith(isFinished: true)));
    });
    on<ExpireRoundEvent>((event, emit) {
      final game = state.game;
      final round = game.round;
      if (round.question?.id != event.questionId ||
          round.startedAtHostMicros != event.startedAt ||
          round.question?.hasTimeLimit != true ||
          round.timerStartedAtHostMicros == null ||
          round.hasSoftTimer ||
          !round.status.acceptsInput ||
          (game.poker?.betting ?? false)) {
        return;
      }
      if (_draftWait != null) return;
      final end =
          round.timerStartedAtHostMicros! +
          round.question!.timeLimit.inMicroseconds +
          game.roundExtraTime.inMicroseconds;
      if (_waitsForLate(game, end, event, emit)) return;
      _graceTimer?.cancel();
      if (round.nextCandidate != null) {
        _onLockBuzzer(const LockBuzzerEvent(), emit);
        return;
      }
      _expire(_settleDrafts(game, end), emit);
    });
  }

  /// How long the engine waits for in-flight presses before locking the buzzer.
  final Duration buzzerGraceWindow;
  final bool autoContinueBuzzer;

  final NowMicros _now;
  final List<Question> _initialBank;
  final JeopardyBoard? _initialBoard;

  /// Whether the scoring follows the teams made in the lobby
  /// ([_withModeOfTeams]): the quiz has none, and the host did not choose.
  bool _modeFollowsTeams;
  Timer? _graceTimer;
  final Timer Function(Duration, void Function()) _createTimer;
  Timer? _roundTimer;

  /// Time teams have to replace their answer in a hosted or previewed game.
  static const defaultAnswerCountdown = Duration(seconds: 5);

  /// Time to replace answers after every team answered; zero closes at once.
  final Duration answerCountdown;

  Timer? _countdownTimer;

  /// Grace in a hosted or previewed game, see [draftGrace].
  static const defaultDraftGrace = Duration(milliseconds: 500);

  /// How long the host waits for drafts that were under way when the answers
  /// closed; only drafts from before that instant count. Zero: no wait.
  final Duration draftGrace;

  /// Wait after a time limit in a hosted or previewed game, see [expiryGrace].
  static const defaultExpiryGrace = Duration(seconds: 1);

  /// How long the host waits after a time limit for presses and answers that
  /// were given before it and are still under way (#235). It includes the
  /// wait for drafts. Zero: what arrives after the limit does not count.
  final Duration expiryGrace;

  /// Browsers only count whole milliseconds, see [duelWithin].
  static const defaultDuelWithin = Duration(milliseconds: 1);

  /// Presses less than this apart count as simultaneous, and a duel decides
  /// (#234). Zero: no duels.
  final Duration duelWithin;
  Timer? _duelTimer;

  /// Lead before a buzzer opens in a hosted or previewed game, see
  /// [buzzerLead].
  static const defaultBuzzerLead = Duration(milliseconds: 1500);

  /// How long before it opens the moment of a buzzer is sent to all devices
  /// (#231). Zero: the buzzer opens with the question.
  final Duration buzzerLead;

  /// See [buzzerReadyTimeout].
  static const defaultBuzzerReadyTimeout = Duration(seconds: 3);

  /// How long a device that does not report ready may hold up the buzzer.
  final Duration buzzerReadyTimeout;

  /// Players whose device reports when it is ready for a buzzer; kept by the
  /// hub. All others (older versions, bots) count as ready.
  final Set<String> readyReporters = {};
  final Set<String> _readyIds = {};
  Timer? _readyTimer;

  /// Time of the question a saved game had used up before its buzzer opens.
  int _usedMicros = 0;

  /// The last draft of every player in the running round.
  final Map<String, AnswerDraft> _drafts = {};

  /// Hidden stages of revealed pictures (#100) per picture and settings, so
  /// that they are computed once.
  final Map<String, List<MediaAsset>> _stagesByPicture = {};
  bool _preparingStages = false;

  /// How many pictures have their hidden stages (#100), for tests.
  int get preparedPictures => _stagesByPicture.length;

  /// Set while the host waits for drafts of a closed round.
  _DraftWait? _draftWait;
  Timer? _draftTimer;

  /// Ends the current Meme-Party phase (#116).
  Timer? _memeTimer;

  /// Captions in progress of the Meme-Party round, the last one per player;
  /// outside [GameState] like the answer drafts.
  final Map<String, MemeEntry> _memeDrafts = {};

  /// Draws templates and the voting order of the Meme-Party.
  final math.Random _memeRandom;
  final StreamController<String> _draftChanges = StreamController.broadcast(
    sync: true,
  );

  /// Players whose draft changed.
  Stream<String> get draftChanges => _draftChanges.stream;

  /// TVs whose browser refuses to start media with sound.
  final MediaScreens mediaScreens = MediaScreens();

  /// Pictures of creative tasks of the round on stage (#101).
  final CreativeUploads creativeUploads = CreativeUploads();

  /// The own pictures of the players (#167).
  final PlayerAvatars avatars = PlayerAvatars();

  /// Takes [bytes] as the picture of [playerId] (server side), `null` removes
  /// it. Returns whether it was accepted.
  bool setAvatar(String playerId, Uint8List? bytes) {
    if (!state.game.allowAvatars) return false;
    MediaAsset? asset;
    if (bytes == null) {
      avatars.remove(playerId);
    } else {
      asset = avatars.store(playerId, bytes);
      if (asset == null) return false;
    }
    add(PlayerAvatarChangedEvent(playerId: playerId, avatarId: asset?.id));
    return true;
  }

  /// Stores a picture of [playerId] for the round on stage (server side);
  /// `null` when it is refused.
  MediaAsset? storeCreativeUpload(
    String playerId,
    Uint8List bytes,
    String mimeType,
  ) {
    final round = state.game.round;
    if (round.question is! CreativeQuestion ||
        !round.status.acceptsInput ||
        !state.game.players.containsKey(playerId)) {
      return null;
    }
    return creativeUploads.store(
      playerId,
      round.startedAtHostMicros ?? 0,
      bytes,
      mimeType,
    );
  }

  /// Remote controls of the host (#98).
  final CoHostRegistry coHosts = CoHostRegistry();

  /// Plays the quiz without a quizmaster when the host switches it on (#103).
  late final Autopilot autopilot = Autopilot(
    add: add,
    state: () => state.game,
    states: stream.map((state) => state.game),
    now: _now,
    createTimer: _createTimer,
  );

  /// Live reactions and the player chat (#106, #112), outside `GameState`.
  final SocialFeed social = SocialFeed();

  /// Accepts a reaction of [playerId] or says why not (server side).
  SocialRefusal? react(String playerId, Reaction reaction) =>
      social.react(state.game, playerId, reaction, _now());

  /// Posts a chat message of [playerId] or says why not (server side).
  /// [toTeam] only reaches the own team (#189).
  SocialRefusal? postChat(
    String playerId,
    String text, {
    bool toTeam = false,
  }) => social.post(state.game, playerId, text, _now(), toTeam: toTeam);

  /// Handles and keys of the uploads guests preload in the lobby; created
  /// with the first guest, the question bank never changes afterwards.
  late final MediaPreloadRegistry mediaPreload = MediaPreloadRegistry(
    state.game,
  );

  /// How far every device got with preloading.
  final MediaPreloadStatuses mediaPreloadStatuses = MediaPreloadStatuses();

  /// Whether the answers are closed but drafts under way may still arrive.
  bool get isWaitingForDrafts => _draftWait != null;

  /// The current draft of [playerId] in the running round.
  AnswerDraft? draftOf(String playerId) => switch (_drafts[playerId]) {
    final draft? when _belongsToRound(draft, state.game.round) => draft,
    _ => null,
  };

  /// What the team of [playerId] enters in the running round, for its members
  /// only: empty when they answer alone or their team may not answer.
  List<AnswerDraft> teamDraftsOf(String playerId) {
    final game = state.game;
    final teamId = game.sharedAnswerTeamOf(playerId);
    if (teamId == null ||
        game.round.status == RoundStatus.revealed ||
        (game.poker?.betting ?? false) ||
        _rejectParticipant(game.round, playerId) != null) {
      return const [];
    }
    return [
      for (final member in game.players.values)
        if (member.teamId == teamId) ?draftOf(member.id)?.preview(),
    ];
  }

  static bool _belongsToRound(AnswerDraft draft, RoundState round) =>
      draft.questionId == round.question?.id &&
      draft.roundStartedAt == round.startedAtHostMicros;
  final String? recoverySessionId;
  final Map<String, String> resumeTokenHashes;
  final SessionAccess access;
  final Set<String> recoveryPlayerIds;
  final Map<String, String> identityTransfers = {};
  Future<void> Function()? persistRecovery;
  GameState? committedRecoveryGame;
  GameState get publishedGame {
    final game = committedRecoveryGame ?? state.game;
    return state.game.recoveryPaused
        ? game.copyWith(recoveryPaused: true, tvMediaPaused: true)
        : game;
  }

  @override
  void on<E extends QuizEngineEvent>(
    EventHandler<E, QuizEngineState> handler, {
    EventTransformer<E>? transformer,
  }) {
    super.on<E>((event, emit) async {
      if (state.game.recoveryPaused &&
          event is! ResumeRecoveredGameEvent &&
          event is! RebindRecoveredPlayerEvent &&
          event is! PlayerJoinedEvent &&
          event is! PlayerLeftEvent &&
          event is! TimeSyncEvent) {
        emit(
          state.copyWith(
            notice: 'Recovery paused. Confirm how to resume first.',
          ),
        );
        return;
      }
      await handler(event, emit);
    }, transformer: transformer);
  }

  void _onResumeRecoveredGame(
    ResumeRecoveredGameEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    final game = state.game;
    if (!game.recoveryPaused) return;
    final round = game.round;
    // Saved while late answers were checked: that wait starts over.
    final start = round.startedAtHostMicros;
    final delta = _now() - game.hostTimeMicros;
    AnswerSubmission shift(AnswerSubmission answer) =>
        AnswerSubmission.fromJson({
          ...answer.toJson(),
          'clientTimestampMicros': answer.clientTimestampMicros + delta,
          'hostTimestampMicros': answer.hostTimestampMicros + delta,
        });
    emit(
      _publish(
        game.copyWith(
          recoveryPaused: false,
          tvMediaPaused: true,
          meme: _resumedMeme(
            game.meme,
            delta,
            restart: event.timerPolicy == RecoveryTimerPolicy.restart,
          ),
          round: round.copyWith(
            status: round.checkingLate ? RoundStatus.acceptingAnswers : null,
            startedAtHostMicros: start == null ? null : start + delta,
            timerRestartedAtHostMicros:
                event.timerPolicy == RecoveryTimerPolicy.restart
                ? _now()
                : round.timerRestartedAtHostMicros == null
                ? null
                : round.timerRestartedAtHostMicros! + delta,
            hintTimesMicros: [
              for (final time in round.hintTimesMicros) time + delta,
            ],
            recoverySoftTimer:
                event.timerPolicy == RecoveryTimerPolicy.soft ||
                (event.timerPolicy == RecoveryTimerPolicy.savedTime &&
                    round.recoverySoftTimer),
            answers: round.answers.map(
              (id, answer) => MapEntry(id, shift(answer)),
            ),
            replacedAnswers: [
              for (final answer in round.replacedAnswers) shift(answer),
            ],
            answerDeadlineMicros: round.answerDeadlineMicros == null
                ? null
                : _now() + answerCountdown.inMicroseconds,
            buzzerQueue: round.buzzerQueue
                .map(
                  (press) => BuzzerPress(
                    playerId: press.playerId,
                    questionId: press.questionId,
                    clientTimestampMicros: press.clientTimestampMicros + delta,
                    clockOffsetMicros: press.clockOffsetMicros,
                  ),
                )
                .toList(),
          ),
        ),
        notice: 'Recovered game resumed. Media stays paused.',
      ),
    );
    if (state.game.round.status.acceptsInput &&
        state.game.round.nextCandidate != null) {
      add(const LockBuzzerEvent());
    }
  }

  /// The host clock, exposed so the UI can render latency relative to it.
  int get hostNowMicros =>
      state.game.recoveryPaused ? state.game.hostTimeMicros : _now();

  @override
  Future<void> close() {
    _graceTimer?.cancel();
    _roundTimer?.cancel();
    _countdownTimer?.cancel();
    _draftTimer?.cancel();
    _readyTimer?.cancel();
    _duelTimer?.cancel();
    _memeTimer?.cancel();
    unawaited(_draftChanges.close());
    unawaited(social.close());
    unawaited(autopilot.close());
    unawaited(coHosts.close());
    mediaScreens.close();
    mediaPreloadStatuses.close();
    unawaited(access.close());
    return super.close();
  }

  ({
    GameState before,
    RosterChange change,
    int logLength,
    int? roundStart,
    RoundStatus roundStatus,
    int completed,
    int history,
    int corrections,
    Set<String> teamIds,
  })?
  _rosterUndo;

  /// The last change of teams or players by the host that can still be
  /// taken back: nothing else in the roster changed since, no question was
  /// started or scored and no score was corrected. Kept in memory only.
  RosterChange? get undoableRosterChange {
    final undo = _rosterUndo;
    final game = state.game;
    if (undo == null ||
        game.rosterLog.length != undo.logLength ||
        game.round.startedAtHostMicros != undo.roundStart ||
        game.round.status != undo.roundStatus ||
        game.completedQuestionIds.length != undo.completed ||
        game.scores.history.length != undo.history ||
        game.corrections.length != undo.corrections) {
      return null;
    }
    return undo.change;
  }

  String? correctionUndoError(ManualCorrection entry) {
    final game = state.game;
    if (game.recoveryPaused) return 'Zuerst die Wiederherstellung fortsetzen.';
    if (entry.reversesId != null) {
      return 'Gegenkorrekturen können nicht zurückgenommen werden.';
    }
    if (!game.corrections.contains(entry)) return 'Unbekannte Korrektur.';
    if (game.corrections.any((e) => e.reversesId == entry.id)) {
      return 'Diese Korrektur wurde bereits zurückgenommen.';
    }
    if (entry.targetsTeam) {
      if (entry.teamId == null ||
          !game.teams.containsKey(entry.teamId) ||
          entry.teamDeltas.keys.any((id) => !game.teams.containsKey(id))) {
        return 'Die betroffenen Teilnehmer oder Teams wurden verändert.';
      }
    } else {
      final player = game.players[entry.playerId];
      if (player == null ||
          (game.mode is TeamMode ? player.teamId : null) != entry.teamId ||
          entry.scoreDeltas.keys.any((id) => !game.players.containsKey(id))) {
        return 'Die betroffenen Teilnehmer oder Teams wurden verändert.';
      }
    }
    for (final delta in entry.chipDeltas.entries) {
      final chips = game.poker?.chips[delta.key];
      if (chips == null || chips - delta.value < 0) {
        return 'Ausgezahlte Chips wurden bereits eingesetzt. Rücknahme gesperrt.';
      }
    }
    switch (entry.kind) {
      case CorrectionKind.points:
      case CorrectionKind.chips:
        return null;
      case CorrectionKind.answer:
        if (game.round.question?.id != entry.questionId ||
            game.round.startedAtHostMicros != entry.roundStartedAt ||
            game.round.status == RoundStatus.revealed ||
            game.round.answerVerdicts[entry.playerId] != entry.afterValue ||
            !game.round.answers.containsKey(entry.playerId)) {
          return 'Die Runde wurde bereits aufgelöst oder die Bewertung verändert.';
        }
        final index = game.corrections.indexOf(entry);
        final reversed = game.corrections.map((e) => e.reversesId).toSet();
        if (game.corrections
            .skip(index + 1)
            .any(
              (e) =>
                  e.kind == CorrectionKind.answer &&
                  e.reversesId == null &&
                  !reversed.contains(e.id) &&
                  e.playerId == entry.playerId &&
                  e.questionId == entry.questionId &&
                  e.roundStartedAt == entry.roundStartedAt,
            )) {
          return 'Zuerst die spätere Bewertung zurücknehmen.';
        }
        return null;
      case CorrectionKind.buzzer:
        if (game.round != entry.afterRound ||
            game.jeopardy != entry.afterJeopardy ||
            (entry.afterKnockout != null &&
                game.knockout != entry.afterKnockout) ||
            game.poker?.copyWith(
                  chips: entry.afterPoker?.chips,
                  eliminations: entry.afterPoker?.eliminations,
                ) !=
                entry.afterPoker ||
            game.isFinished != entry.afterFinished) {
          return 'Weitere Spielaktionen hängen von dieser Bewertung ab.';
        }
        return null;
    }
  }

  /// The highest wager the picking team may place on a Daily Double.
  ///
  /// Classic rule: the team's own score, but never less than the most
  /// valuable row so that a team in the red can still take part.
  int maxDailyDoubleWager(GameState game) {
    final jeopardy = game.jeopardy;
    if (jeopardy == null) return 0;
    final teamScore = game.mode is TeamMode
        ? game.teamScores[jeopardy.currentTeamId] ?? 0
        : game.scores.byPlayer[jeopardy.currentTeamId] ?? 0;
    final highest = jeopardy.board.highestRowPoints;
    return teamScore > highest ? teamScore : highest;
  }
}

/// The answers are closed; drafts and, after a time limit, answers and presses
/// from before the end may still arrive.
final class _DraftWait {
  const _DraftWait({
    required this.questionId,
    required this.startedAt,
    required this.endMicros,
    required this.resume,
    this.late = false,
  });

  final String questionId;
  final int startedAt;

  /// Only drafts from before this host instant count.
  final int endMicros;

  /// What closed the answers and goes on after the wait.
  final QuizEngineEvent resume;

  /// Whether the time limit closed them, so that every screen says that late
  /// answers are being checked.
  final bool late;

  _DraftWait then(QuizEngineEvent next) => _DraftWait(
    questionId: questionId,
    startedAt: startedAt,
    endMicros: endMicros,
    resume: next,
    late: late,
  );
}
