/// The one place that decides who is ahead of whom.
library;

import 'game_state.dart';
import 'player.dart';
import 'team.dart';

/// Assigns competition places (1, 1, 3, …) to [entries], best first.
///
/// [compare] returns a negative value when its first argument is ahead and 0
/// for a shared place; [tieBreak] only orders entries that share a place.
List<(T, int)> rankEntries<T>(
  Iterable<T> entries,
  int Function(T a, T b) compare, {
  int Function(T a, T b)? tieBreak,
}) {
  final sorted = entries.toList()
    ..sort((a, b) {
      final order = compare(a, b);
      return order != 0 || tieBreak == null ? order : tieBreak(a, b);
    });
  final ranked = <(T, int)>[];
  for (final (index, entry) in sorted.indexed) {
    ranked.add((
      entry,
      index > 0 && compare(sorted[index - 1], entry) == 0
          ? ranked[index - 1].$2
          : index + 1,
    ));
  }
  return ranked;
}

/// Compares two team ids of [game]; negative when [a] is ahead.
///
/// In a poker session teams with chips come first, then teams that have none
/// but are still in the game (all-in), then the eliminated ones with the last
/// one to leave first.
int compareTeams(GameState game, String a, String b) {
  final byLives = compareKnockout(game, a, b);
  if (byLives != 0) return byLives;
  final scores = game.teamScores;
  final byScore = (scores[b] ?? 0).compareTo(scores[a] ?? 0);
  final poker = game.poker;
  if (byScore != 0 || poker == null) return byScore;
  final outA = poker.eliminations[a];
  final outB = poker.eliminations[b];
  if (outA == outB) return 0;
  if (outA == null) return -1;
  if (outB == null) return 1;
  return outB.compareTo(outA);
}

/// Knock-out order of two participant ids of [game] (#102): those still in
/// the game first (more lives ahead), then the ones that went out, the last
/// one to leave first. 0 outside a knock-out session and for equal state.
int compareKnockout(GameState game, String a, String b) {
  final knockout = game.knockout;
  if (knockout == null) return 0;
  final outA = knockout.isOut(a);
  final outB = knockout.isOut(b);
  if (outA != outB) return outA ? 1 : -1;
  if (!outA) return knockout.livesOf(b).compareTo(knockout.livesOf(a));
  return (knockout.eliminations[b] ?? 0).compareTo(
    knockout.eliminations[a] ?? 0,
  );
}

/// All teams of [game] with their place, best first.
List<(Team, int)> rankTeams(GameState game) => rankEntries(
  game.teams.values,
  (a, b) => compareTeams(game, a.id, b.id),
  tieBreak: (a, b) => _byName(a.name, b.name, a.id, b.id),
);

/// All players of [game] with their place, best first.
List<(Player, int)> rankPlayers(GameState game) =>
    rankEntries(game.players.values, (a, b) {
      // In a solo knock-out the players are the participants.
      if (game.mode is! TeamMode) {
        final byLives = compareKnockout(game, a.id, b.id);
        if (byLives != 0) return byLives;
      }
      return game.scores.scoreOf(b.id).compareTo(game.scores.scoreOf(a.id));
    }, tieBreak: (a, b) => _byName(a.name, b.name, a.id, b.id));

int _byName(String nameA, String nameB, String idA, String idB) {
  final order = nameA.toLowerCase().compareTo(nameB.toLowerCase());
  return order != 0 ? order : idA.compareTo(idB);
}
