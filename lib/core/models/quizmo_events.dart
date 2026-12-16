/// Neutral events of a running quiz for smart home integrations (#111).
///
/// They are derived from what the TV shows (the redacted guest snapshot) and
/// nothing else, so no light ever tells an answer, a hidden stake or who has
/// answered already. Home Assistant receives them as `quizmo_*` events; what
/// the room does with them is up to its automations.
library;

import 'package:equatable/equatable.dart';

import 'game_state.dart';
import 'json.dart';
import 'question.dart';
import 'round.dart';
import 'standings.dart';
import 'team_color.dart';

final class QuizmoEvent extends Equatable {
  const QuizmoEvent(this.type, [this.data = const {}]);

  /// Event type in Home Assistant, e.g. `quizmo_answers_open`.
  final String type;
  final JsonMap data;

  @override
  List<Object?> get props => [type, data];

  @override
  String toString() => '$type $data';
}

/// Colour data of team [id] in [game], for lights.
JsonMap _team(GameState game, String? id) {
  final team = game.teams[id];
  if (team == null) return {'team': game.participantName(id) ?? id};
  final color = TeamColor.nearest(team.colorValue);
  final rgb = team.colorValue & 0xFFFFFF;
  return {
    'team': team.name,
    'color': color.name,
    'rgb': [(rgb >> 16) & 0xFF, (rgb >> 8) & 0xFF, rgb & 0xFF],
  };
}

/// The events between the guest snapshots [before] (`null`: first one) and
/// [after]. Both must be redacted snapshots (TV view).
List<QuizmoEvent> quizmoEvents(GameState? before, GameState after) {
  final events = <QuizmoEvent>[];
  final round = after.round;
  final old = before?.round ?? RoundState.idle;
  final question = round.question;
  final sameRound =
      old.startedAtHostMicros == round.startedAtHostMicros &&
      old.question?.id == question?.id;

  if (before == null || (!before.isStarted && after.isStarted)) {
    if (after.isStarted) events.add(const QuizmoEvent('quizmo_game_started'));
  }
  if (before != null && quizmoGameLeft(before) && !after.isStarted) {
    events.add(quizmoAborted);
  }
  if (after.activeSlide case final slide?
      when after.showsSlide && before?.activeSlide?.id != slide.id) {
    events.add(
      QuizmoEvent('quizmo_slide', {
        'title': slide.title,
        if (slide.category != null) 'category': slide.category,
      }),
    );
  }
  if (question != null && !sameRound) {
    events.add(
      QuizmoEvent('quizmo_question_started', {
        'kind': question.kindLabel,
        if (question.category != null) 'category': question.category,
        'number': after.completedQuestionIds.length + 1,
        'timeLimitSeconds': question.timeLimit.inSeconds,
        'buzzer': !question.answeredByEveryone,
      }),
    );
  }
  final opened =
      round.status == RoundStatus.acceptingAnswers &&
      (!sameRound || old.status != RoundStatus.acceptingAnswers) &&
      !(after.poker?.betting ?? false);
  final bettingClosed =
      (before?.poker?.betting ?? false) &&
      !(after.poker?.betting ?? false) &&
      sameRound;
  if (bettingClosed) events.add(const QuizmoEvent('quizmo_betting_closed'));
  if (opened ||
      (bettingClosed && round.status == RoundStatus.acceptingAnswers)) {
    events.add(const QuizmoEvent('quizmo_answers_open'));
  }
  if (sameRound &&
      old.status == RoundStatus.acceptingAnswers &&
      round.status == RoundStatus.locked) {
    events.add(const QuizmoEvent('quizmo_answers_closed'));
  }
  // Who buzzed is on the TV.
  if (round.activePlayerId case final playerId?
      when playerId != old.activePlayerId || !sameRound) {
    final player = after.players[playerId];
    events.add(
      QuizmoEvent('quizmo_buzzer', {
        'player': player?.name ?? playerId,
        ..._team(after, after.participantId(player)),
      }),
    );
  }
  if (sameRound && round.shownHintCount > old.shownHintCount) {
    events.add(QuizmoEvent('quizmo_hint', {'number': round.shownHintCount}));
  }
  if (round.status == RoundStatus.revealed &&
      (!sameRound || old.status != RoundStatus.revealed) &&
      question != null &&
      !after.resultsHidden) {
    if (round.snowflake != null) {
      events.add(const QuizmoEvent('quizmo_snowflake_revealed'));
    } else {
      final answers = round.answers.values.toList();
      final correct = answers
          .where((answer) => (round.accuracyFor(answer) ?? 0) >= 1)
          .length;
      final buzzerCorrect = round.buzzerAnswerCorrect;
      final total = answers.length;
      events.add(
        QuizmoEvent('quizmo_revealed', {
          'answers': total,
          'correct': correct,
          'result': total == 0
              ? (buzzerCorrect ? 'correct' : 'none')
              : correct == total
              ? 'correct'
              : correct == 0
              ? 'wrong'
              : correct * 2 > total
              ? 'mostlyCorrect'
              : 'mostlyWrong',
        }),
      );
    }
  }
  final jeopardy = after.jeopardy;
  if (jeopardy != null &&
      jeopardy.pendingDailyDoubleId != null &&
      before?.jeopardy?.pendingDailyDoubleId == null) {
    events.add(
      QuizmoEvent('quizmo_daily_double', _team(after, jeopardy.currentTeamId)),
    );
  }
  for (final play in after.jokers?.plays ?? const []) {
    final known =
        before?.jokers?.plays.any(
          (earlier) =>
              earlier.jokerId == play.jokerId && earlier.teamId == play.teamId,
        ) ??
        false;
    if (!known) {
      events.add(
        QuizmoEvent('quizmo_joker', {
          'joker': play.jokerId,
          ..._team(after, play.teamId),
        }),
      );
    }
  }
  for (final id in after.participantIds) {
    final out = after.eliminatedAt(id) != null;
    final wasOut = before?.eliminatedAt(id) != null;
    if (out && !wasOut && before != null) {
      events.add(QuizmoEvent('quizmo_team_out', _team(after, id)));
    }
  }
  if (after.isFinished && !(before?.isFinished ?? false)) {
    final winner = rankTeams(after).firstOrNull;
    events.add(
      QuizmoEvent('quizmo_game_over', {
        if (winner != null && !after.resultsHidden)
          ..._team(after, winner.$1.id),
      }),
    );
  }
  return events;
}

/// A started quiz that ends without a winner: played again from the lobby or
/// left by the host. The room can go back to normal.
const quizmoAborted = QuizmoEvent('quizmo_game_aborted');

/// Whether leaving [game] now would end it early.
bool quizmoGameLeft(GameState game) => game.isStarted && !game.isFinished;

/// Seconds left at which `quizmo_time_remaining` is sent; the last one also
/// starts the final countdown.
const quizmoTimeMarks = [30, 20, 10];

/// The time event for a mark of [quizmoTimeMarks].
QuizmoEvent quizmoTimeEvent(int seconds) => seconds <= 10
    ? QuizmoEvent('quizmo_final_countdown', {'seconds': seconds})
    : QuizmoEvent('quizmo_time_remaining', {'seconds': seconds});

/// Whether [question] runs against a clock the room can follow.
bool hasQuizmoClock(Question? question) => question?.hasTimeLimit ?? false;
