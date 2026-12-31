/// Finds the awards of a finished game (#165). Every award asks the data for
/// what it needs (a press, a distance, a stake), never the format or the kind
/// of question; without data there is no award.
library;

import '../models/award.dart';
import '../models/game_state.dart';
import '../models/markdown_text.dart';
import '../models/report_round.dart';
import '../models/score_chart.dart';
import 'session_report.dart';

/// At most this many awards, in a fixed order.
const maxAwards = 5;

/// Questions a game needs before it honours anybody.
const minQuestionsForAwards = 3;

/// The awards of [game], the host's full state, with its [report] and the
/// [progress] of the standings.
List<Award> quizAwards(
  GameState game,
  SessionReport report,
  List<ProgressSeries> progress,
) {
  if (game.playedQuestions() < minQuestionsForAwards) return const [];
  return [
    ?_fastestBuzzer(game),
    ?_bullseye(game),
    ?_comeback(progress),
    ?_streak(game, report),
    ?_snowflake(game, report),
    ?_boldStake(game),
  ].take(maxAwards).toList();
}

/// The award of a finished Meme-Party; its results are public, so every
/// device finds it by itself. A finale (#245) decides it: nobody else is
/// honoured beside the "Meme des Abends".
Award? memeAward(GameState game) {
  final finale = game.meme?.finale;
  if (finale?.winners case final winners? when winners.isNotEmpty) {
    return MemeFinaleAward(
      winners: _players(game, winners),
      votes: finale!.tally![winners.first]!,
    );
  }
  final history = game.meme?.history ?? const [];
  // A buddy is worth as much here as in the points of the rounds (#213).
  final buddyLikes = game.meme?.scoring.buddyLikes ?? 0;
  final found = <(int, String)>[];
  var best = 0.0;
  for (final (index, round) in history.indexed) {
    for (final result in round) {
      final votes = result.likes + buddyLikes * result.buddies;
      if (votes > best) {
        best = votes;
        found.clear();
      }
      if (votes == best && votes > 0) found.add((index, result.authorId));
    }
  }
  if (found.isEmpty || found.length > 3) return null;
  final (round, author) = found.first;
  final result = history[round].firstWhere((r) => r.authorId == author);
  return TopMemeAward(
    winners: _players(game, {for (final (_, id) in found) id}),
    round: round + 1,
    likes: result.likes,
    buddies: result.buddies,
  );
}

List<AwardWinner> _players(GameState game, Iterable<String> ids) => [
  for (final id in ids)
    AwardWinner(id: id, name: game.players[id]?.name ?? _lastName(game, id)),
];

/// A player who left keeps the name of the last question they were in.
String _lastName(GameState game, String id) =>
    game.reportRounds.reversed
        .map((record) => record.players[id]?.name)
        .nonNulls
        .firstOrNull ??
    id;

String _prompt(ReportRound record) =>
    markdownToPlain(record.round.question!.prompt);

Award? _fastestBuzzer(GameState game) {
  int? best;
  final winners = <String>{};
  String? question;
  for (final record in game.reportRounds) {
    for (final MapEntry(key: id, value: press) in record.presses.entries) {
      // A press the host judged wrong was no good one.
      if (record.round.buzzerVerdicts[id] == 0) continue;
      final elapsed =
          record.round.acceptedElapsedMicros[id] ??
          (record.round.startedAtHostMicros == null
              ? null
              : record.round
                    .elapsedAt(press.hostTimestampMicros)
                    .inMicroseconds);
      if (elapsed == null || elapsed <= 0) continue;
      if (best == null || elapsed < best) {
        best = elapsed;
        winners.clear();
        question = _prompt(record);
      }
      if (elapsed == best) winners.add(id);
    }
  }
  return best == null
      ? null
      : FastestBuzzerAward(
          winners: _players(game, winners),
          elapsedMicros: best,
          question: question,
        );
}

Award? _bullseye(GameState game) {
  double? best;
  final winners = <String>{};
  ReportRound? at;
  var label = '';
  for (final record in game.reportRounds) {
    for (final answer in record.round.answers.values) {
      final precision = record.round.question!.precisionOf(answer);
      if (precision == null) continue;
      if (best == null || precision.miss < best) {
        best = precision.miss;
        winners.clear();
        at = record;
        label = precision.label;
      }
      // The same miss at another question is another story.
      if (precision.miss == best && identical(at, record)) {
        winners.add(answer.playerId);
      }
    }
  }
  // Far off is no bullseye, however far off the others were.
  return best == null || best > 0.25
      ? null
      : BullseyeAward(
          winners: _players(game, winners),
          answer: label,
          question: _prompt(at!),
        );
}

Award? _comeback(List<ProgressSeries> progress) {
  final series = [
    for (final entry in progress)
      if (entry.values.last != null) entry,
  ];
  if (series.length < 3) return null;
  int scoreOf(ProgressSeries entry, int phase) =>
      entry.values[phase] ?? -(1 << 30);
  int place(ProgressSeries entry, int phase) =>
      1 +
      series
          .where((other) => scoreOf(other, phase) > scoreOf(entry, phase))
          .length;
  final last = series.first.values.length - 1;
  var best = 2; // at least two places
  final found = <(ProgressSeries, int, int)>[];
  for (final entry in series) {
    final end = place(entry, last);
    var lowest = end;
    for (var phase = 1; phase < last; phase++) {
      final now = place(entry, phase);
      if (now > lowest) lowest = now;
    }
    final gain = lowest - end;
    if (gain > best) {
      best = gain;
      found.clear();
    }
    if (gain == best) found.add((entry, lowest, end));
  }
  if (found.isEmpty) return null;
  // Equal climbs from other places: the one that ended higher.
  found.sort((a, b) => a.$3.compareTo(b.$3));
  final (_, from, to) = found.first;
  return ComebackAward(
    winners: [
      for (final (entry, start, end) in found)
        if (start == from && end == to)
          AwardWinner(id: entry.id, name: entry.name),
    ],
    from: from,
    to: to,
  );
}

/// The participants (teams, or players alone) with the most of what [count]
/// gives for the rows of one participant, at least [least].
({List<AwardWinner> winners, int count})? _most(
  SessionReport report,
  int least,
  int Function(Map<int, List<ReportAnswer>> byPhase) count,
) {
  final rows = <String, Map<int, List<ReportAnswer>>>{};
  final names = <String, String>{};
  for (final row in report.answers) {
    final id = row.teamId ?? row.playerId;
    names[id] = row.teamId == null ? row.player : row.team ?? id;
    ((rows[id] ??= {})[row.phase] ??= []).add(row);
  }
  final counts = {
    for (final entry in rows.entries) entry.key: count(entry.value),
  };
  final best = counts.values.fold(0, (a, b) => a > b ? a : b);
  final winners = [
    for (final entry in counts.entries)
      if (entry.value == best)
        AwardWinner(id: entry.key, name: names[entry.key]!),
  ];
  // What everybody has is no award.
  if (best < least || (winners.length > 1 && winners.length == counts.length)) {
    return null;
  }
  return (winners: winners, count: best);
}

Award? _streak(GameState game, SessionReport report) {
  if (game.snowflake != null) return null; // nothing is right or wrong
  final most = _most(report, 3, (byPhase) {
    var run = 0;
    var longest = 0;
    for (final rows in byPhase.values) {
      if (rows.any((row) => row.status == ReportAnswerStatus.correct)) {
        run++;
        if (run > longest) longest = run;
      } else if (rows.any(
        (row) => switch (row.status) {
          ReportAnswerStatus.incorrect || ReportAnswerStatus.partial => true,
          // Not being the first at the buzzer breaks nothing.
          ReportAnswerStatus.noAnswer => !row.buzzer,
          _ => false,
        },
      )) {
        run = 0;
      }
    }
    return longest;
  });
  return most == null
      ? null
      : StreakAward(winners: most.winners, count: most.count);
}

Award? _snowflake(GameState game, SessionReport report) {
  if (game.snowflake == null) return null;
  final most = _most(
    report,
    2,
    (byPhase) => byPhase.values
        .where((rows) => rows.any((row) => row.accuracy == 1))
        .length,
  );
  return most == null
      ? null
      : SnowflakeAward(winners: most.winners, count: most.count);
}

Award? _boldStake(GameState game) {
  final poker = game.poker;
  if (poker == null) return null;
  var before = <String, int>{};
  var best = 0;
  final winners = <String, String>{};
  String? question;
  for (final record in game.reportRounds) {
    for (final MapEntry(key: team, value: stake) in record.wagers.entries) {
      final had = before[team] ?? poker.startingChips;
      final wonAllIn =
          stake > 0 && stake == had && (record.chips[team] ?? 0) > had;
      if (!wonAllIn || stake < best) continue;
      if (stake > best) {
        best = stake;
        winners.clear();
        question = _prompt(record);
      }
      winners[team] =
          game.finalTeamName(team) ?? record.teamNames[team] ?? team;
    }
    before = {...before, ...record.chips};
  }
  return best == 0
      ? null
      : BoldStakeAward(
          winners: [
            for (final entry in winners.entries)
              AwardWinner(id: entry.key, name: entry.value),
          ],
          chips: best,
          question: question,
        );
}
