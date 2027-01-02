/// Input vocabulary of the [QuizEngineBloc].
///
/// Every state transition of a session is expressed as one of these events,
/// regardless of whether it originates from the host UI, from a web socket
/// frame or from a test.
library;

import 'dart:typed_data';

import 'package:equatable/equatable.dart';

import '../models/models.dart';

/// Base type of every engine input.
sealed class QuizEngineEvent extends Equatable {
  /// Const constructor for the sealed hierarchy.
  const QuizEngineEvent();

  @override
  List<Object?> get props => const [];
}

enum RecoveryTimerPolicy { savedTime, restart, soft }

final class PauseForRecoveryEvent extends QuizEngineEvent {
  const PauseForRecoveryEvent();
}

final class ResumeRecoveredGameEvent extends QuizEngineEvent {
  const ResumeRecoveredGameEvent(this.timerPolicy);
  final RecoveryTimerPolicy timerPolicy;
  @override
  List<Object?> get props => [timerPolicy];
}

final class RebindRecoveredPlayerEvent extends QuizEngineEvent {
  const RebindRecoveredPlayerEvent({
    required this.playerId,
    required this.temporaryPlayerId,
  });
  final String playerId;
  final String temporaryPlayerId;
  @override
  List<Object?> get props => [playerId, temporaryPlayerId];
}

/// A client completed the join handshake.
///
/// Re-joining with a known id is idempotent and simply flips the player back to
/// connected, which is what makes a browser refresh survivable.
final class PlayerJoinedEvent extends QuizEngineEvent {
  /// Registers [player].
  const PlayerJoinedEvent(this.player, {this.createdTeam});

  /// The joining participant.
  final Player player;

  final Team? createdTeam;

  @override
  List<Object?> get props => [player, createdTeam];
}

final class RenameTeamEvent extends QuizEngineEvent {
  const RenameTeamEvent({required this.playerId, required this.name});
  final String playerId;
  final String name;
  @override
  List<Object?> get props => [playerId, name];
}

final class ExpireRoundEvent extends QuizEngineEvent {
  const ExpireRoundEvent(this.questionId, this.startedAt);
  final String questionId;
  final int startedAt;
  @override
  List<Object?> get props => [questionId, startedAt];
}

/// A client's socket closed.
final class PlayerLeftEvent extends QuizEngineEvent {
  /// Marks [playerId] as disconnected.
  const PlayerLeftEvent(this.playerId);

  /// Identifier of the leaving participant.
  final String playerId;

  @override
  List<Object?> get props => [playerId];
}

/// The device of [playerId] shows the question and measured its clock, so the
/// buzzer may open (#231).
final class BuzzerReadyEvent extends QuizEngineEvent {
  const BuzzerReadyEvent({required this.playerId, required this.run});

  final String playerId;

  /// The release the report belongs to (`BuzzerRelease.run`).
  final int run;

  @override
  List<Object?> get props => [playerId, run];
}

/// A press in a duel (#234), for the signal at [signalAtMicros].
final class DuelPressEvent extends QuizEngineEvent {
  const DuelPressEvent({
    required this.playerId,
    required this.signalAtMicros,
    required this.hostTimestampMicros,
  });

  final String playerId;
  final int signalAtMicros;
  final int hostTimestampMicros;

  @override
  List<Object?> get props => [playerId, signalAtMicros, hostTimestampMicros];
}

/// Evaluates the round of the duel whose signal was at [signalAtMicros].
final class FinishDuelEvent extends QuizEngineEvent {
  const FinishDuelEvent(this.signalAtMicros);

  final int signalAtMicros;

  @override
  List<Object?> get props => [signalAtMicros];
}

/// Opens the buzzer although devices are missing: they had their time.
final class ReleaseBuzzerEvent extends QuizEngineEvent {
  const ReleaseBuzzerEvent(this.run);

  final int run;

  @override
  List<Object?> get props => [run];
}

/// A client reported a refreshed clock estimate.
final class TimeSyncEvent extends QuizEngineEvent {
  /// Records the sync quality of [playerId].
  const TimeSyncEvent({
    required this.playerId,
    required this.clockOffsetMicros,
    required this.roundTripMicros,
    this.clockUnsure = false,
  });

  /// Identifier of the reporting participant.
  final String playerId;

  /// How far the client clock runs ahead of the host clock.
  final int clockOffsetMicros;

  /// Round trip time backing the offset.
  final int roundTripMicros;

  /// Whether the probes of the device disagree.
  final bool clockUnsure;

  @override
  List<Object?> get props => [
    playerId,
    clockOffsetMicros,
    roundTripMicros,
    clockUnsure,
  ];
}

/// Assigns [playerId] to a team, or clears the assignment.
final class AssignTeamEvent extends QuizEngineEvent {
  /// Moves [playerId] into [teamId].
  const AssignTeamEvent({required this.playerId, required this.teamId});

  /// Identifier of the participant.
  final String playerId;

  /// Target team, or `null` to play solo.
  final String? teamId;

  @override
  List<Object?> get props => [playerId, teamId];
}

/// Switches the competition mode.
final class ChangeGameModeEvent extends QuizEngineEvent {
  /// Applies [mode].
  const ChangeGameModeEvent(this.mode);

  /// The new mode.
  final GameMode mode;

  @override
  List<Object?> get props => [mode];
}

/// Puts the question with [questionId] on stage and opens it for input.
final class StartRoundEvent extends QuizEngineEvent {
  /// Starts the round for [questionId].
  const StartRoundEvent(this.questionId);

  /// Identifier of the question in the bank.
  final String questionId;

  @override
  List<Object?> get props => [questionId];
}

/// Starts the first question that has not been revealed yet.
final class NextQuestionEvent extends QuizEngineEvent {
  /// Advances to the next pending question.
  const NextQuestionEvent();
}

/// A player picked an option of a `MultipleChoiceQuestion`.
final class SubmitAnswerEvent extends QuizEngineEvent {
  /// Records [answer].
  const SubmitAnswerEvent(this.answer);

  /// The submission, carrying the latency adjusted timestamp.
  final AnswerSubmission answer;

  @override
  List<Object?> get props => [answer];
}

/// A player hit the buzzer of a `BuzzerQuestion`.
final class BuzzerPressEvent extends QuizEngineEvent {
  /// Records [press].
  const BuzzerPressEvent(this.press);

  /// The press, carrying the latency adjusted timestamp.
  final BuzzerPress press;

  @override
  List<Object?> get props => [press];
}

/// Closes the buzzer grace window and hands the floor to the fastest press.
///
/// Raised automatically by the engine's grace timer, and manually by the host
/// when they do not want to wait for stragglers.
final class LockBuzzerEvent extends QuizEngineEvent {
  /// Locks the buzzer.
  const LockBuzzerEvent();
}

/// The quizmaster judged the spoken answer of the active player.
final class JudgeBuzzerEvent extends QuizEngineEvent {
  /// Accepts or rejects the answer of the active player.
  const JudgeBuzzerEvent({
    required this.wasCorrect,
    this.reason,
    this.playerId,
    this.questionId,
    this.startedAtHostMicros,
    this.resolvedAttempts,
  });

  final String? reason;
  final String? playerId;
  final String? questionId;
  final int? startedAtHostMicros;
  final int? resolvedAttempts;

  /// Whether the spoken answer was accepted.
  final bool wasCorrect;

  @override
  List<Object?> get props => [
    wasCorrect,
    reason,
    playerId,
    questionId,
    startedAtHostMicros,
    resolvedAttempts,
  ];
}

/// The host accepted or rejected a written answer in a specific round.
final class JudgeAnswerEvent extends QuizEngineEvent {
  /// Creates a verdict tied to the displayed question and its opening time.
  const JudgeAnswerEvent({
    required this.playerId,
    required this.questionId,
    required this.startedAtHostMicros,
    required this.wasCorrect,
    this.reason,
  });

  final String playerId;
  final String questionId;
  final int startedAtHostMicros;
  final bool wasCorrect;
  final String? reason;

  @override
  List<Object?> get props => [
    playerId,
    questionId,
    startedAtHostMicros,
    wasCorrect,
    reason,
  ];
}

/// Switches the verbal answer mode: players answer aloud and the host
/// judges every participant, whether or not they typed an answer.
///
/// Applies to the round on stage as long as nothing was judged in it yet,
/// otherwise from the next round on.
final class SetVerbalAnswersEvent extends QuizEngineEvent {
  const SetVerbalAnswersEvent(this.enabled);

  final bool enabled;

  @override
  List<Object?> get props => [enabled];
}

/// Switches "category slide before every question" (`GameState.categorySlides`).
/// Applies from the next question on.
final class SetCategorySlidesEvent extends QuizEngineEvent {
  const SetCategorySlidesEvent(this.enabled);

  final bool enabled;

  @override
  List<Object?> get props => [enabled];
}

/// Host setting (#78): whether teams may rename themselves and whether
/// players may create teams when they join. `null` keeps a value.
final class SetTeamPolicyEvent extends QuizEngineEvent {
  const SetTeamPolicyEvent({this.allowTeamRename, this.allowTeamCreation});

  final bool? allowTeamRename;
  final bool? allowTeamCreation;

  @override
  List<Object?> get props => [allowTeamRename, allowTeamCreation];
}

/// The host renames a team (#79); unlike [RenameTeamEvent] never blocked by
/// the team policy.
final class AdminRenameTeamEvent extends QuizEngineEvent {
  const AdminRenameTeamEvent({required this.teamId, required this.name});

  final String teamId;
  final String name;

  @override
  List<Object?> get props => [teamId, name];
}

/// The host gives a team another palette colour (#79).
final class RecolorTeamEvent extends QuizEngineEvent {
  const RecolorTeamEvent({required this.teamId, required this.color});

  final String teamId;
  final TeamColor color;

  @override
  List<Object?> get props => [teamId, color];
}

/// The host creates an empty team (#79). Pokerchips teams get the starting
/// chips.
final class CreateTeamEvent extends QuizEngineEvent {
  const CreateTeamEvent(this.name, {this.teamId});

  final String name;

  /// Id of the new team; generated when `null`.
  final String? teamId;

  @override
  List<Object?> get props => [name, teamId];
}

/// The host deletes a team between questions (#79). Its members move to
/// [moveToTeamId] or play solo (not in Pokerchips, where everybody needs a
/// team). Points, chips and jokers of the team are gone; played questions
/// stay in the protocol.
final class RemoveTeamEvent extends QuizEngineEvent {
  const RemoveTeamEvent(this.teamId, {this.moveToTeamId});

  final String teamId;
  final String? moveToTeamId;

  @override
  List<Object?> get props => [teamId, moveToTeamId];
}

/// The host merges team [sourceTeamId] into [targetTeamId] between questions
/// (#79): all members move to the target. With [addScores] the target gets
/// the points (or chips) of both, otherwise it keeps its own.
final class MergeTeamsEvent extends QuizEngineEvent {
  const MergeTeamsEvent({
    required this.sourceTeamId,
    required this.targetTeamId,
    this.addScores = true,
  });

  final String sourceTeamId;
  final String targetTeamId;
  final bool addScores;

  @override
  List<Object?> get props => [sourceTeamId, targetTeamId, addScores];
}

/// One team of a draw (#166): an existing one with [teamId], or a new one.
final class DrawnTeam extends Equatable {
  const DrawnTeam({
    required this.name,
    required this.colorValue,
    required this.playerIds,
    this.teamId,
  });

  final String? teamId;
  final String name;
  final int colorValue;
  final List<String> playerIds;

  @override
  List<Object?> get props => [teamId, name, colorValue, playerIds];
}

/// The host takes a random draw of the teams (#166) between questions, as one
/// change that can be undone. Without [keepTeams] the teams that are not
/// drawn disappear, unless a player who was left out of the draw is in them.
final class DrawTeamsEvent extends QuizEngineEvent {
  const DrawTeamsEvent(this.teams, {this.keepTeams = true});

  final List<DrawnTeam> teams;
  final bool keepTeams;

  @override
  List<Object?> get props => [teams, keepTeams];
}

/// Takes back the last change of teams or players the host made (#79), as
/// long as the game did not move on since (see
/// `QuizEngineBloc.undoableRosterChange`).
final class UndoRosterChangeEvent extends QuizEngineEvent {
  const UndoRosterChangeEvent();

  @override
  List<Object?> get props => const [];
}

/// The host renames a player (#79), with the same name rules as joining.
final class RenamePlayerEvent extends QuizEngineEvent {
  const RenamePlayerEvent({required this.playerId, required this.name});

  final String playerId;
  final String name;

  @override
  List<Object?> get props => [playerId, name];
}

/// Host setting (#81): who sees the stakes of other teams.
final class SetStakeVisibilityEvent extends QuizEngineEvent {
  const SetStakeVisibilityEvent(this.visibility);

  final StakeVisibility visibility;

  @override
  List<Object?> get props => [visibility];
}

/// The host shows the stakes of the question on stage to everybody (#81),
/// e.g. for the show on the TV.
final class RevealStakesEvent extends QuizEngineEvent {
  const RevealStakesEvent();

  @override
  List<Object?> get props => const [];
}

/// Reason stored by the "no reason" button of the point change dialog.
const kNoReasonGiven = '🤷';

/// Manually gives or takes points (chips in a poker session).
///
/// Exactly one of [playerId] and [teamId] names the target. A team target
/// books the points on the team itself, without picking one of its players.
/// [reason] is mandatory and must not be blank; use [kNoReasonGiven] when the
/// quizmaster does not want to explain the change.
///
/// When [questionId] is given, the change is bound to that running round and
/// rejected once the round changed; otherwise it is a free change that is
/// allowed between questions as well.
final class CorrectScoreEvent extends QuizEngineEvent {
  const CorrectScoreEvent({
    required this.requestId,
    required this.delta,
    required this.reason,
    this.playerId,
    this.teamId,
    this.questionId,
    this.roundStartedAt,
  });

  final String requestId;
  final String? playerId;
  final String? teamId;
  final String? questionId;
  final int? roundStartedAt;
  final int delta;
  final String reason;

  @override
  List<Object?> get props => [
    requestId,
    playerId,
    teamId,
    questionId,
    roundStartedAt,
    delta,
    reason,
  ];
}

final class UndoCorrectionEvent extends QuizEngineEvent {
  const UndoCorrectionEvent(this.correctionId, {this.reason});
  final String correctionId;
  final String? reason;

  @override
  List<Object?> get props => [correctionId, reason];
}

/// Closes the round, books the points and publishes the solution.
final class RevealRoundEvent extends QuizEngineEvent {
  /// Reveals the round.
  const RevealRoundEvent();
}

/// The host's verdict on one answer.
typedef AnswerGrade = ({bool correct, String reason});

/// The host judged the closed answers of the round on stage together: all
/// verdicts are booked and the round is revealed (or passed on) in one step.
final class ConfirmGradesEvent extends QuizEngineEvent {
  const ConfirmGradesEvent({
    required this.questionId,
    required this.startedAtHostMicros,
    required this.grades,
  });

  final String questionId;
  final int startedAtHostMicros;

  /// Verdicts by the player whose answer is judged.
  final Map<String, AnswerGrade> grades;

  @override
  List<Object?> get props => [questionId, startedAtHostMicros, grades];
}

/// A player changed their input without sending it.
final class UpdateDraftEvent extends QuizEngineEvent {
  const UpdateDraftEvent(this.draft);
  final AnswerDraft draft;
  @override
  List<Object?> get props => [draft];
}

/// The wait for drafts that were under way when the answers closed is over.
final class AdoptDraftsEvent extends QuizEngineEvent {
  const AdoptDraftsEvent(this.questionId, this.startedAt);
  final String questionId;
  final int startedAt;
  @override
  List<Object?> get props => [questionId, startedAt];
}

/// Closes the answers after every team answered: sent by the countdown
/// ([deadlineMicros] set) or by the host to skip it.
final class EndAnswerCountdownEvent extends QuizEngineEvent {
  const EndAnswerCountdownEvent({this.deadlineMicros});

  /// The countdown that ran out; a restarted one ignores the event.
  final int? deadlineMicros;

  @override
  List<Object?> get props => [deadlineMicros];
}

/// Finishes the game after the last question: guests then get the final
/// page with standings and protocol, and deferred solutions are published.
///
/// With [early] the host ends the game before every question is played; a
/// running round is then cancelled without scoring. The host UI asks for a
/// confirmation first.
final class FinishQuizEvent extends QuizEngineEvent {
  /// Finishes the game.
  const FinishQuizEvent({this.early = false});

  /// Whether unplayed questions or a running round may be skipped.
  final bool early;

  @override
  List<Object?> get props => [early];
}

/// Clears scores, history and round, keeping players and question bank.
final class ResetGameEvent extends QuizEngineEvent {
  /// Resets the session.
  const ResetGameEvent();
}

/// Takes a revealed question off the stage and returns to the board.
final class CloseRoundEvent extends QuizEngineEvent {
  /// Closes the revealed round.
  const CloseRoundEvent();
}

/// The quizmaster clicked the Jeopardy cell that holds [questionId].
///
/// A Daily Double does not start the round yet: it waits for
/// [PlaceDailyDoubleWagerEvent].
final class SelectJeopardyCellEvent extends QuizEngineEvent {
  /// Picks the cell of [questionId] for the team whose turn it is.
  const SelectJeopardyCellEvent(this.questionId, {this.playerId});
  final String? playerId;

  /// Identifier of the question the cell references.
  final String questionId;

  @override
  List<Object?> get props => [questionId, playerId];
}

/// Fixes the wager of the pending Daily Double and opens its question.
final class PlaceDailyDoubleWagerEvent extends QuizEngineEvent {
  /// Risks [wager] points.
  const PlaceDailyDoubleWagerEvent(
    this.wager, {
    this.playerId,
    this.questionId,
  });
  final String? playerId;
  final String? questionId;

  /// Points the picking team bets.
  final int wager;

  @override
  List<Object?> get props => [wager, playerId, questionId];
}

/// Sets who may answer the questions of the board in this game.
final class SetBoardAnswerersEvent extends QuizEngineEvent {
  /// Lets [answerers] answer from the next question on.
  const SetBoardAnswerersEvent(this.answerers);

  final BoardAnswerers answerers;

  @override
  List<Object?> get props => [answerers];
}

/// Hands the next pick to [teamId], overriding the automatic rotation.
final class SetJeopardyTurnEvent extends QuizEngineEvent {
  /// Gives [teamId] the pick.
  const SetJeopardyTurnEvent(this.teamId);

  /// The team that picks next.
  final String teamId;

  @override
  List<Object?> get props => [teamId];
}

final class PlacePokerWagerEvent extends QuizEngineEvent {
  const PlacePokerWagerEvent({
    required this.playerId,
    required this.wager,
    this.questionId,
    this.roundStartedAt,
  });
  final String playerId;

  /// The question the stake is for, when the player knows it.
  final String? questionId;

  /// Start of the round the stake is for; guests use it while the question
  /// is hidden behind its category.
  final int? roundStartedAt;
  final int wager;

  /// Whether the stake belongs to [round].
  bool addresses(RoundState round) =>
      (questionId != null && questionId == round.question?.id) ||
      (roundStartedAt != null && roundStartedAt == round.startedAtHostMicros);
  @override
  List<Object?> get props => [playerId, questionId, roundStartedAt, wager];
}

final class OpenPokerAnswersEvent extends QuizEngineEvent {
  const OpenPokerAnswersEvent();
  @override
  List<Object?> get props => [];
}

final class SetJeopardyOrderEvent extends QuizEngineEvent {
  const SetJeopardyOrderEvent(this.teamIds);
  final List<String> teamIds;
  @override
  List<Object?> get props => [teamIds];
}

final class SetPlayerOrderEvent extends QuizEngineEvent {
  const SetPlayerOrderEvent(this.playerIds);
  final List<String> playerIds;
  @override
  List<Object?> get props => [playerIds];
}

final class ConfirmQuestionPickEvent extends QuizEngineEvent {
  const ConfirmQuestionPickEvent({
    required this.questionId,
    required this.playerId,
    required this.accepted,
  });
  final String questionId;
  final String playerId;
  final bool accepted;
  @override
  List<Object?> get props => [questionId, playerId, accepted];
}

enum TvMediaAction { play, pause, restart }

final class ControlTvMediaEvent extends QuizEngineEvent {
  const ControlTvMediaEvent(this.action);
  final TvMediaAction action;
  @override
  List<Object?> get props => [action];
}

/// The host jumped to [position] in the medium [mediaKey]; the TV follows.
final class SeekTvMediaEvent extends QuizEngineEvent {
  const SeekTvMediaEvent({required this.mediaKey, required this.position});
  final String mediaKey;
  final Duration position;
  @override
  List<Object?> get props => [mediaKey, position];
}

/// After the reveal the host switches the TV between the solution media
/// (default) and the media of the question.
final class ShowRevealMediaEvent extends QuizEngineEvent {
  const ShowRevealMediaEvent({required this.questionMedia});
  final bool questionMedia;
  @override
  List<Object?> get props => [questionMedia];
}

final class KickPlayerEvent extends QuizEngineEvent {
  const KickPlayerEvent(this.playerId, {this.ban = false});
  final String playerId;
  final bool ban;
  @override
  List<Object?> get props => [playerId, ban];
}

final class MergePlayersEvent extends QuizEngineEvent {
  const MergePlayersEvent({
    required this.sourcePlayerId,
    required this.targetPlayerId,
  });
  final String sourcePlayerId;
  final String targetPlayerId;
  @override
  List<Object?> get props => [sourcePlayerId, targetPlayerId];
}

final class ReopenBuzzerEvent extends QuizEngineEvent {
  const ReopenBuzzerEvent({this.forAll = false});

  final bool forAll;

  @override
  List<Object?> get props => [forAll];
}

final class EndRoundEvent extends QuizEngineEvent {
  const EndRoundEvent();
}

final class StartGameEvent extends QuizEngineEvent {
  const StartGameEvent();
}

/// A team plays a joker in the question on stage.
///
/// Sent by a player of the team ([playerId]) or by the host on behalf of
/// [teamId]. [targetTeamId] names the team a joker is aimed at
/// (`Joker.needsTarget`).
final class UseJokerEvent extends QuizEngineEvent {
  /// Creates the event; exactly one of [playerId] and [teamId] is set.
  const UseJokerEvent({
    required this.jokerId,
    this.playerId,
    this.teamId,
    this.targetTeamId,
    this.questionId,
    this.roundStartedAt,
  });

  final String jokerId;
  final String? playerId;
  final String? teamId;
  final String? targetTeamId;

  /// Question the player saw; the play is dropped when it changed meanwhile.
  final String? questionId;

  /// Start of the round the player saw (`RoundState.startedAtHostMicros`).
  /// Used instead of [questionId] in the category phase, where guests do not
  /// know the question yet.
  final int? roundStartedAt;

  @override
  List<Object?> get props => [
    jokerId,
    playerId,
    teamId,
    targetTeamId,
    questionId,
    roundStartedAt,
  ];
}

/// The host takes back a joker [teamId] played in the question on stage,
/// while the betting is still open (e.g. a misclick).
final class RevokeJokerEvent extends QuizEngineEvent {
  /// Creates the event.
  const RevokeJokerEvent({required this.teamId, required this.jokerId});

  final String teamId;
  final String jokerId;

  @override
  List<Object?> get props => [teamId, jokerId];
}

/// The host reveals the question after the category phase of a poker
/// session (`PokerState.questionHidden`); stakes may be placed from now on.
final class RevealPokerQuestionEvent extends QuizEngineEvent {
  const RevealPokerQuestionEvent();

  @override
  List<Object?> get props => const [];
}

/// The host shows the interstitial slide [slideId] on the TV and the player
/// devices. Allowed while no question is running; the next question hides it.
final class ShowSlideEvent extends QuizEngineEvent {
  const ShowSlideEvent(this.slideId);

  final String slideId;

  @override
  List<Object?> get props => [slideId];
}

/// The host hides the interstitial slide on stage.
final class HideSlideEvent extends QuizEngineEvent {
  const HideSlideEvent();

  @override
  List<Object?> get props => const [];
}

/// The host shows the next hint of the question on stage. [shownHints] is the
/// number of hints the host saw as shown, so a double tap shows only one.
final class ShowHintEvent extends QuizEngineEvent {
  const ShowHintEvent({required this.questionId, required this.shownHints});

  final String questionId;
  final int shownHints;

  @override
  List<Object?> get props => [questionId, shownHints];
}

/// The host takes back the hint shown last; its cost no longer counts, also
/// for answers given in the meantime.
final class TakeBackHintEvent extends QuizEngineEvent {
  const TakeBackHintEvent({required this.questionId, required this.shownHints});

  final String questionId;
  final int shownHints;

  @override
  List<Object?> get props => [questionId, shownHints];
}

/// The host corrects the lives of a knock-out participant (#102). Only while
/// no answers are open; a participant with lives again is back in the game.
final class AdjustLivesEvent extends QuizEngineEvent {
  /// Gives [participantId] [delta] lives more (negative: fewer).
  const AdjustLivesEvent(this.participantId, this.delta);

  final String participantId;
  final int delta;

  @override
  List<Object?> get props => [participantId, delta];
}

/// The host starts a run of the reaction game in the lobby (#174).
final class StartWarmupEvent extends QuizEngineEvent {
  const StartWarmupEvent();
  @override
  List<Object?> get props => const [];
}

/// The host ends the reaction game.
final class StopWarmupEvent extends QuizEngineEvent {
  const StopWarmupEvent();
  @override
  List<Object?> get props => const [];
}

/// A player pressed in the reaction game, at [hostTimestampMicros] of the
/// host clock. [synced] says whether that time can be trusted.
final class WarmupPressEvent extends QuizEngineEvent {
  const WarmupPressEvent({
    required this.playerId,
    required this.hostTimestampMicros,
    this.synced = true,
  });
  final String playerId;
  final int hostTimestampMicros;
  final bool synced;
  @override
  List<Object?> get props => [playerId, hostTimestampMicros, synced];
}

/// The host switches the awards at the end (#165).
final class SetShowAwardsEvent extends QuizEngineEvent {
  const SetShowAwardsEvent(this.value);
  final bool value;
  @override
  List<Object?> get props => [value];
}

/// The host decides when players may send reactions (#106).
final class SetReactionPolicyEvent extends QuizEngineEvent {
  const SetReactionPolicyEvent(this.policy);
  final ReactionPolicy policy;
  @override
  List<Object?> get props => [policy];
}

/// The host switches the chat (#112), its display on the TV or the chats of
/// the teams (#189).
final class SetChatSettingsEvent extends QuizEngineEvent {
  const SetChatSettingsEvent({this.enabled, this.onTv, this.teams});
  final bool? enabled;
  final bool? onTv;
  final bool? teams;
  @override
  List<Object?> get props => [enabled, onTv, teams];
}

/// The host makes the TV light or dark (`GameState.tvLight`, #188).
final class SetTvLightEvent extends QuizEngineEvent {
  const SetTvLightEvent(this.light);
  final bool light;
  @override
  List<Object?> get props => [light];
}

/// The host shows the room code on the TV or hides it
/// (`GameState.tvRoomCode`, #228).
final class SetTvRoomCodeEvent extends QuizEngineEvent {
  const SetTvRoomCodeEvent(this.shown);
  final bool shown;
  @override
  List<Object?> get props => [shown];
}

/// The host picks the colour vision mode of the TV (#163).
final class SetTvColorVisionEvent extends QuizEngineEvent {
  const SetTvColorVisionEvent(this.vision);
  final ColorVision vision;
  @override
  List<Object?> get props => [vision];
}

/// A player has a new picture (#167), already stored in `engine.avatars`;
/// `null` removed it.
final class PlayerAvatarChangedEvent extends QuizEngineEvent {
  const PlayerAvatarChangedEvent({required this.playerId, this.avatarId});
  final String playerId;
  final String? avatarId;
  @override
  List<Object?> get props => [playerId, avatarId];
}

/// The host takes a player's picture away for the rest of the lobby.
final class RemovePlayerAvatarEvent extends QuizEngineEvent {
  const RemovePlayerAvatarEvent(this.playerId);
  final String playerId;
  @override
  List<Object?> get props => [playerId];
}

/// The host allows or forbids own pictures (`GameState.allowAvatars`).
final class SetAvatarPolicyEvent extends QuizEngineEvent {
  const SetAvatarPolicyEvent({required this.allowed});
  final bool allowed;
  @override
  List<Object?> get props => [allowed];
}

/// The host switches the short sounds of the TV (`GameState.tvSounds`).
/// The host picks the style of the session (#149): of the quiz, or of the
/// party in a Meme-Party.
final class SetLookStyleEvent extends QuizEngineEvent {
  const SetLookStyleEvent(this.style);
  final LookStyle style;
  @override
  List<Object?> get props => [style];
}

final class SetTvSoundsEvent extends QuizEngineEvent {
  const SetTvSoundsEvent(this.enabled);
  final bool enabled;
  @override
  List<Object?> get props => [enabled];
}

/// The host mutes (and removes the messages of) a player in the chat, or
/// lets the player write again.
final class MutePlayerEvent extends QuizEngineEvent {
  const MutePlayerEvent(this.playerId, {required this.muted});
  final String playerId;
  final bool muted;
  @override
  List<Object?> get props => [playerId, muted];
}

/// The host deletes a chat message.
final class DeleteChatEvent extends QuizEngineEvent {
  const DeleteChatEvent(this.entryId);
  final String entryId;
  @override
  List<Object?> get props => [entryId];
}

/// A player reacts (local path of the preview; the server calls
/// `QuizEngineBloc.react` directly to answer with a refusal code).
final class ReactEvent extends QuizEngineEvent {
  const ReactEvent({required this.playerId, required this.reaction});
  final String playerId;
  final Reaction reaction;
  @override
  List<Object?> get props => [playerId, reaction];
}

/// A player writes in the chat (local path of the preview).
final class PostChatEvent extends QuizEngineEvent {
  const PostChatEvent({
    required this.playerId,
    required this.text,
    this.toTeam = false,
  });
  final String playerId;
  final String text;

  /// Only for the own team (#189).
  final bool toTeam;
  @override
  List<Object?> get props => [playerId, text, toTeam];
}

/// A player gives a played question a thumb up or down after the quiz
/// (#173); `null` takes it back.
final class RateQuestionEvent extends QuizEngineEvent {
  const RateQuestionEvent({
    required this.playerId,
    required this.questionId,
    required this.up,
  });
  final String playerId;
  final String questionId;
  final bool? up;
  @override
  List<Object?> get props => [playerId, questionId, up];
}

/// A player votes for a submission of the gallery (#101); a later vote
/// replaces the earlier one until the host ends the vote.
final class CastVoteEvent extends QuizEngineEvent {
  const CastVoteEvent({required this.playerId, required this.entryId});
  final String playerId;
  final String entryId;
  @override
  List<Object?> get props => [playerId, entryId];
}

/// A picture of a creative task (local path of the preview; the server
/// stores uploads directly).
final class StoreCreativeUploadEvent extends QuizEngineEvent {
  const StoreCreativeUploadEvent({
    required this.playerId,
    required this.bytes,
    required this.mimeType,
  });
  final String playerId;
  final Uint8List bytes;
  final String mimeType;
  @override
  List<Object?> get props => [playerId, bytes.length, mimeType];
}

// Meme-Party (#116) ------------------------------------------------------------

/// Whether the party ends with a finale (#245), and the points of its winner
/// (0: the title alone). A host setting of this session, until it starts.
final class SetMemeFinaleEvent extends QuizEngineEvent {
  const SetMemeFinaleEvent({required this.plays, required this.points});
  final bool plays;
  final int points;
  @override
  List<Object?> get props => [plays, points];
}

/// Shows the next meme of the finale, the vote after the last one, or the
/// result after the vote. [step] is the one it was meant for (stale presses
/// are ignored).
final class NextMemeFinaleEvent extends QuizEngineEvent {
  const NextMemeFinaleEvent({this.step});
  final int? step;
  @override
  List<Object?> get props => [step];
}

/// [playerId] picks the meme of [authorId] as the favourite of the finale;
/// a new choice replaces the old one.
final class VoteMemeFinaleEvent extends QuizEngineEvent {
  const VoteMemeFinaleEvent({required this.playerId, required this.authorId});
  final String playerId;
  final String authorId;
  @override
  List<Object?> get props => [playerId, authorId];
}

/// The host starts the next Meme-Party round (or finishes the game after the
/// last one).
final class StartMemeRoundEvent extends QuizEngineEvent {
  const StartMemeRoundEvent();
}

/// A player draws another template.
final class RerollMemeEvent extends QuizEngineEvent {
  const RerollMemeEvent(this.playerId);
  final String playerId;
  @override
  List<Object?> get props => [playerId];
}

/// A player's caption: [done] hands it in, otherwise it is a draft that
/// counts when the writing closes.
final class SubmitMemeEvent extends QuizEngineEvent {
  const SubmitMemeEvent({
    required this.playerId,
    required this.entry,
    this.done = true,
    this.suggestBoxes = false,
  });
  final String playerId;
  final MemeEntry entry;
  final bool done;

  /// The player proposes the template's boxes plus the own extra boxes as
  /// the template's text boxes (handed in memes only).
  final bool suggestBoxes;
  @override
  List<Object?> get props => [playerId, entry, done, suggestBoxes];
}

/// A player finds the template being captioned good or bad (`null` takes
/// the verdict back).
final class RateMemeTemplateEvent extends QuizEngineEvent {
  const RateMemeTemplateEvent({
    required this.playerId,
    required this.imageId,
    required this.verdict,
  });
  final String playerId;
  final String imageId;
  final MemeTemplateVerdict? verdict;
  @override
  List<Object?> get props => [playerId, imageId, verdict];
}

/// The host gives a template other text boxes (from a suggestion or the box
/// editor); between rounds only.
final class ApplyMemeBoxesEvent extends QuizEngineEvent {
  const ApplyMemeBoxesEvent({
    required this.imageId,
    required this.boxes,
    this.crop,
  });
  final String imageId;
  final List<MemeTextBox> boxes;

  /// The part of the picture the [boxes] stand on (#214); `null`: all of it.
  final MemeCrop? crop;
  @override
  List<Object?> get props => [imageId, boxes, crop];
}

/// The host discards the box suggestion of [playerId] for [imageId].
final class DismissMemeSuggestionEvent extends QuizEngineEvent {
  const DismissMemeSuggestionEvent({
    required this.imageId,
    required this.playerId,
  });
  final String imageId;
  final String playerId;
  @override
  List<Object?> get props => [imageId, playerId];
}

/// The host closes the writing early and starts the vote.
final class CloseMemeWritingEvent extends QuizEngineEvent {
  const CloseMemeWritingEvent();
}

/// A player rates the meme on stage ([votingIndex]); [buddy] gives it the
/// player's Meme Buddy of the round ([MemeScoring.buddyLikes] likes).
final class RateMemeEvent extends QuizEngineEvent {
  const RateMemeEvent({
    required this.playerId,
    required this.votingIndex,
    required this.vote,
    this.buddy = false,
  });
  final String playerId;
  final int votingIndex;
  final MemeVote vote;
  final bool buddy;
  @override
  List<Object?> get props => [playerId, votingIndex, vote, buddy];
}

/// The host switches "Wer war's?" on or off, with [points] for every right
/// guess (0 to guess just for fun).
final class SetMemeGuessEvent extends QuizEngineEvent {
  const SetMemeGuessEvent({required this.plays, required this.points});
  final bool plays;
  final int points;
  @override
  List<Object?> get props => [plays, points];
}

/// The host switches the bonus for drawing seldom on or off, with [points]
/// for whoever stays with the first template.
final class SetMemeRerollBonusEvent extends QuizEngineEvent {
  const SetMemeRerollBonusEvent({required this.plays, required this.points});
  final bool plays;
  final int points;
  @override
  List<Object?> get props => [plays, points];
}

/// A player takes [authorId] for the author of the meme on stage
/// ([votingIndex]); empty for "no idea".
final class GuessMemeAuthorEvent extends QuizEngineEvent {
  const GuessMemeAuthorEvent({
    required this.playerId,
    required this.votingIndex,
    required this.authorId,
  });
  final String playerId;
  final int votingIndex;
  final String authorId;
  @override
  List<Object?> get props => [playerId, votingIndex, authorId];
}

/// Shows the next meme of the vote (or the round result after the last).
/// [votingIndex] is the meme it was meant for (stale timers are ignored).
final class NextMemeEvent extends QuizEngineEvent {
  const NextMemeEvent({this.votingIndex});
  final int? votingIndex;
  @override
  List<Object?> get props => [votingIndex];
}

/// The time of a Meme-Party phase ran out (engine timer).
final class MemeDeadlineEvent extends QuizEngineEvent {
  const MemeDeadlineEvent(this.deadlineMicros);
  final int deadlineMicros;
  @override
  List<Object?> get props => [deadlineMicros];
}

/// The host sets the points of the ratings.
final class SetMemeScoringEvent extends QuizEngineEvent {
  const SetMemeScoringEvent(this.scoring);
  final MemeScoring scoring;
  @override
  List<Object?> get props => [scoring];
}

/// The host plays without time limits (waits for everybody) or with them.
final class SetMemeNoTimeLimitsEvent extends QuizEngineEvent {
  const SetMemeNoTimeLimitsEvent(this.value);
  final bool value;
  @override
  List<Object?> get props => [value];
}

/// The host changes rounds, times, rerolls or extra texts of the running
/// Meme-Party (#160). Host settings for this session: the quiz keeps its own
/// values. `null` keeps a value.
final class SetMemeRoundSettingsEvent extends QuizEngineEvent {
  const SetMemeRoundSettingsEvent({
    this.rounds,
    this.writeSeconds,
    this.voteSeconds,
    this.rerolls,
    this.extraTexts,
  });
  final int? rounds;
  final int? writeSeconds;
  final int? voteSeconds;
  final int? rerolls;
  final int? extraTexts;
  @override
  List<Object?> get props => [
    rounds,
    writeSeconds,
    voteSeconds,
    rerolls,
    extraTexts,
  ];
}

/// The host tells where players get the ZIP of the sets (#161): for all sets,
/// or for the one with [setId]; an empty [link] removes it.
final class SetMemeDownloadLinkEvent extends QuizEngineEvent {
  const SetMemeDownloadLinkEvent(this.link, {this.setId});
  final String link;
  final String? setId;
  @override
  List<Object?> get props => [link, setId];
}

/// The host changes the shares of the sets for this session (#164): a weight
/// per set id, empty for "by size".
final class SetMemeWeightsEvent extends QuizEngineEvent {
  const SetMemeWeightsEvent(this.weights);
  final Map<String, int> weights;
  @override
  List<Object?> get props => [weights];
}

/// The host rates without a clock and moves on by hand (#135).
final class SetMemeManualVotingEvent extends QuizEngineEvent {
  const SetMemeManualVotingEvent(this.value);
  final bool value;
  @override
  List<Object?> get props => [value];
}

/// The host chooses the look of the party.
final class SetMemeStyleEvent extends QuizEngineEvent {
  const SetMemeStyleEvent(this.style);
  final LookStyle style;
  @override
  List<Object?> get props => [style];
}

/// The host lets every round start in another style, picked at random.
final class SetMemeStyleShuffleEvent extends QuizEngineEvent {
  const SetMemeStyleShuffleEvent(this.value);
  final bool value;
  @override
  List<Object?> get props => [value];
}

/// A player's device reports the meme sets it holds.
final class ReportMemeSetsEvent extends QuizEngineEvent {
  const ReportMemeSetsEvent({required this.playerId, required this.available});
  final String playerId;
  final List<MemeSetRef> available;
  @override
  List<Object?> get props => [playerId, available];
}

/// The LAN host sends the pictures to devices without the sets (experimental,
/// #211): set when the room opens, from the host's setting, never by the
/// internet relay.
final class SetMemeStreamingEvent extends QuizEngineEvent {
  const SetMemeStreamingEvent(this.streamed);
  final bool streamed;
  @override
  List<Object?> get props => [streamed];
}
