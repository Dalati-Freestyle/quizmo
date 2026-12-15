/// Which template a Meme-Party player gets (#116). What a meme earns is in
/// `scoring_rules.dart` (`memeRoundPoints`).
library;

import 'dart:math' as math;

/// Picks the template for one player: first the templates handed in least
/// often in this game ([used]), among those the ones this player saw least
/// often ([shownToPlayer], rerolls included), then the ones everybody saw
/// least often ([shownTotal]); [random] breaks ties.
///
/// Templates in [taken] (given to somebody else this round) and [current]
/// (the one being replaced) are skipped while others are left; a pool smaller
/// than the group repeats templates rather than leaving somebody without one.
String? pickMemeTemplate({
  required List<String> pool,
  required math.Random random,
  Set<String> taken = const {},
  String? current,
  Map<String, int> used = const {},
  Map<String, int> shownToPlayer = const {},
  Map<String, int> shownTotal = const {},
}) {
  if (pool.isEmpty) return null;
  var candidates = [
    for (final id in pool)
      if (!taken.contains(id) && id != current) id,
  ];
  if (candidates.isEmpty) {
    candidates = [
      for (final id in pool)
        if (id != current) id,
    ];
  }
  if (candidates.isEmpty) return current;
  for (final counts in [used, shownToPlayer, shownTotal]) {
    final least = candidates.map((id) => counts[id] ?? 0).reduce(math.min);
    candidates = [
      for (final id in candidates)
        if ((counts[id] ?? 0) == least) id,
    ];
  }
  return candidates[random.nextInt(candidates.length)];
}

/// The share of every set (0–1, together 1) in the drawn templates (#164):
/// by [weights], or by the number of templates ([sizes]) without any. A set
/// without templates has no share.
Map<String, double> memeSetShares({
  required Map<String, int> sizes,
  required Map<String, int> weights,
}) {
  final parts = {
    for (final MapEntry(key: id, value: size) in sizes.entries)
      id: size == 0
          ? 0
          : weights.isEmpty
          ? size
          : weights[id] ?? 0,
  };
  final sum = parts.values.fold(0, (sum, part) => sum + part);
  return {
    for (final MapEntry(key: id, value: part) in parts.entries)
      id: sum == 0 ? 0 : part / sum,
  };
}

/// Like [pickMemeTemplate], but first a set of [groups] by its weight, then a
/// template of it. Only sets with a weight above 0 that still have a template
/// for this draw take part; the others share the chance of the rest. When no
/// set has one left, templates repeat within the weighted sets.
String? pickWeightedMemeTemplate({
  required List<({List<String> pool, int weight})> groups,
  required math.Random random,
  Set<String> taken = const {},
  String? current,
  Map<String, int> used = const {},
  Map<String, int> shownToPlayer = const {},
  Map<String, int> shownTotal = const {},
}) {
  final weighted = [
    for (final group in groups)
      if (group.weight > 0) group,
  ];
  final open = [
    for (final group in weighted)
      if (group.pool.any((id) => !taken.contains(id) && id != current)) group,
  ];
  var pool = [for (final group in weighted) ...group.pool];
  if (open.isNotEmpty) {
    var ticket = random.nextInt(
      open.fold(0, (sum, group) => sum + group.weight),
    );
    for (final group in open) {
      pool = group.pool;
      ticket -= group.weight;
      if (ticket < 0) break;
    }
  }
  return pickMemeTemplate(
    pool: pool,
    random: random,
    taken: taken,
    current: current,
    used: used,
    shownToPlayer: shownToPlayer,
    shownTotal: shownTotal,
  );
}

/// Where [author] stood in a vote of [count] memes, from -0.5 (first) to
/// +0.5 (last); 0 for a vote of one.
double memeVotingLateness(int position, int count) =>
    count < 2 ? 0 : position / (count - 1) - 0.5;

/// The order in which the memes of a round are rated (#138, #139): random,
/// so nobody can tell an author from the order, but balanced over the
/// rounds. Of [candidates] random orders the one is taken in which the
/// authors who stood late so far ([lateness], the sum of
/// [memeVotingLateness] of earlier rounds) come early and the early ones
/// late; with no history the first random order is taken. The order never
/// depends on when a meme was handed in.
List<String> memeVotingOrder(
  Iterable<String> authors,
  math.Random random, {
  Map<String, double> lateness = const {},
  int candidates = 12,
}) {
  final pool = authors.toList();
  if (pool.length < 2) return pool;
  double cost(List<String> order) {
    var sum = 0.0;
    for (final (index, author) in order.indexed) {
      sum += (lateness[author] ?? 0) * memeVotingLateness(index, order.length);
    }
    return sum;
  }

  var best = [...pool]..shuffle(random);
  var bestCost = cost(best);
  for (var i = 1; i < candidates; i++) {
    final order = [...pool]..shuffle(random);
    final value = cost(order);
    if (value < bestCost) {
      best = order;
      bestCost = value;
    }
  }
  return best;
}
