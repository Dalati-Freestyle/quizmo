/// Drawing teams at random (#166). Pure Dart.
library;

import 'dart:math' as math;

/// Splits [players] into [count] groups whose sizes differ by one at most.
///
/// With [strength] (the standing of the lobby so far) strong and weak players
/// are spread: sorted by it, equal ones in random order, they are dealt back
/// and forth (1-2-3-3-2-1 …). Without it, everything is random. Which group
/// comes first never tells anything.
List<List<String>> drawTeams(
  Iterable<String> players,
  int count, {
  required math.Random random,
  Map<String, int>? strength,
}) {
  final pool = players.toList()..shuffle(random);
  if (count < 1) return const [];
  if (strength != null) {
    final order = {for (final (index, id) in pool.indexed) id: index};
    pool.sort((a, b) {
      final better = (strength[b] ?? 0).compareTo(strength[a] ?? 0);
      return better != 0 ? better : order[a]!.compareTo(order[b]!);
    });
  }
  final groups = List.generate(count, (_) => <String>[]);
  for (final (index, id) in pool.indexed) {
    final step = index % count;
    final back = (index ~/ count).isOdd;
    groups[back ? count - 1 - step : step].add(id);
  }
  return groups..shuffle(random);
}

/// How many teams hold [players] with about [perTeam] each: never more than
/// [perTeam] in one.
int teamCountFor(int players, int perTeam) =>
    perTeam < 1 || players < 1 ? 0 : (players / perTeam).ceil();
