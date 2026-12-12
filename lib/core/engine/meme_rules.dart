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
