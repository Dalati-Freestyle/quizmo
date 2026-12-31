/// The short sounds ("stings") of the TV at the moments of the show.
///
/// Like the smart home events (`quizmo_events.dart`) they are derived from
/// the redacted guest snapshot only, so no sound ever tells an answer, a
/// hidden stake or who has answered already.
library;

import 'game_state.dart';
import 'look_style.dart';
import 'meme_game.dart';
import 'quizmo_events.dart';

/// A short sound of the TV.
enum TvSting {
  /// A question appears on stage.
  question,

  /// One of the last seconds of the answer clock.
  tick,

  /// The solution is revealed.
  reveal,

  /// The first buzz of a buzzer round.
  buzz,

  /// The game is over: the winner on the final stage.
  winner,
}

/// Seconds before the answer clock ends in which the TV ticks once a second.
const tvTickSeconds = 5;

/// The sting for the step from the guest snapshot [before] to [after]; `null`
/// when nothing is to be heard.
///
/// Both must be redacted snapshots (TV view). Without [before] (the first
/// snapshot after connecting or reconnecting) nothing plays: a TV that joins
/// in the middle of a game stays silent until the next moment. When several
/// moments fall into one step the most important one wins (winner, reveal,
/// buzz, question).
TvSting? tvSting(GameState? before, GameState after) {
  if (before == null || !after.tvSounds) return null;
  final events = {for (final event in quizmoEvents(before, after)) event.type};
  if (events.contains('quizmo_game_over')) return TvSting.winner;
  if (events.contains('quizmo_revealed') ||
      events.contains('quizmo_snowflake_revealed')) {
    return TvSting.reveal;
  }
  final round = after.round;
  final old = before.round;
  final question = round.question;
  // The same rule as the gold flash of the TV. `quizmo_buzzer` would also
  // fire for every later player who gets the floor.
  if (question != null &&
      old.question?.id == question.id &&
      old.startedAtHostMicros == round.startedAtHostMicros &&
      old.buzzerQueue.isEmpty &&
      round.buzzerQueue.isNotEmpty) {
    return TvSting.buzz;
  }
  // A new question on stage (in Pokerchips: once it is uncovered). Not
  // `quizmo_question_started`: that one also fires when the same question
  // starts again (buzzer reopened, steal round), which is no new question.
  if (question != null && old.question?.id != question.id) {
    return TvSting.question;
  }
  return null;
}

/// The second of the final countdown that [remaining] is in: 5 … 1 while at
/// most [tvTickSeconds] are left, else `null` (also at zero).
int? tvCountdownSecond(Duration? remaining) {
  if (remaining == null || remaining <= Duration.zero) return null;
  final second =
      (remaining.inMicroseconds + Duration.microsecondsPerSecond - 1) ~/
      Duration.microsecondsPerSecond;
  return second <= tvTickSeconds ? second : null;
}

/// Follows the snapshots and the answer clock of one TV and says when which
/// [TvSting] is due, each one exactly once.
class TvStingCues {
  GameState? _last;
  int? _clock;
  int? _second;

  /// The snapshot the next one is compared with; `null` after [reset].
  GameState? get last => _last;

  /// The connection was lost: the next snapshot only tells where the game
  /// stands and plays nothing.
  void reset() {
    _last = null;
    _clock = null;
    _second = null;
  }

  /// The sting for the new guest snapshot [game], if any.
  TvSting? snapshot(GameState game) {
    final sting = tvSting(_last, game);
    _last = game;
    return sting;
  }

  /// The tick for the answer clock of the last snapshot with [remaining]
  /// time left (`null`: no clock runs). Call it a few times per second.
  ///
  /// A second ticks once, when the clock enters it. The second in which the
  /// TV first sees a clock (it just connected, or the clock started with five
  /// seconds or fewer) has begun before and stays silent.
  TvSting? clock(Duration? remaining) {
    final game = _last;
    final started = game?.round.timerStartedAtHostMicros;
    if (game == null || started == null || remaining == null) {
      _clock = null;
      _second = null;
      return null;
    }
    final second = tvCountdownSecond(remaining);
    if (_clock != started) {
      _clock = started;
      _second = second;
      return null;
    }
    if (second == _second) return null;
    final entered = second != null && (_second == null || second < _second!);
    _second = second;
    return entered && game.tvSounds ? TvSting.tick : null;
  }
}

/// A short sound of a Meme-Party on the TV; every style (`LookStyle`) has
/// its own set.
enum MemeSting {
  /// A meme appears on stage for the vote.
  arrive,

  /// A rating came in for the meme on stage.
  vote,

  /// The result of a round or the end of the party is shown.
  win,
}

/// The sound of the party for the step from the guest snapshot [before] to
/// [after] with the style it plays in; `null` when nothing is to be heard.
///
/// The same rules as [tvSting]: redacted snapshots only, silence without
/// [before] and with the TV sounds off. A rating only says that somebody
/// rated, never how.
(LookStyle, MemeSting)? memeSting(GameState? before, GameState after) {
  final meme = after.meme;
  final old = before?.meme;
  if (meme == null || old == null || !after.tvSounds) return null;
  (LookStyle, MemeSting) play(MemeSting sting) => (meme.style, sting);
  if (meme.phase != old.phase) {
    return switch (meme.phase) {
      MemePhase.roundResult ||
      MemePhase.finaleResult ||
      MemePhase.finished => play(MemeSting.win),
      MemePhase.voting || MemePhase.finaleShow => play(MemeSting.arrive),
      MemePhase.lobby || MemePhase.writing || MemePhase.finaleVote => null,
    };
  }
  if (meme.phase == MemePhase.finaleShow) {
    return meme.finale?.step != old.finale?.step
        ? play(MemeSting.arrive)
        : null;
  }
  if (meme.phase == MemePhase.finaleVote) {
    final votes = meme.finale?.votes.length ?? 0;
    return votes > (old.finale?.votes.length ?? 0)
        ? play(MemeSting.vote)
        : null;
  }
  if (meme.phase != MemePhase.voting) return null;
  if (meme.votingIndex != old.votingIndex) return play(MemeSting.arrive);
  int ratings(MemeState state) =>
      state.votes['${state.votingIndex}']?.length ?? 0;
  return ratings(meme) > ratings(old) ? play(MemeSting.vote) : null;
}

/// The asset of [sting] in [style].
String memeStingAsset(LookStyle style, MemeSting sting) =>
    'assets/sounds/meme/${style.name}_${sting.name}.wav';
