/// Rules of a Meme-Party without state: whom a vote waits for, and for the
/// finale (#245) which memes get in and whether there is anything to choose.
/// Shared by the engine, the autopilot and the host's view.
library;

import '../models/models.dart';

/// Players who can play along now: joined, and their device holds every set.
/// While the host sends the pictures (#211, #228) a missing set keeps nobody
/// out.
List<String> memeEligiblePlayers(GameState game, MemeState meme) => [
  for (final id in game.orderedPlayerIds)
    if (meme.streamed || (meme.missingSets[id]?.isEmpty ?? true)) id,
];

/// Players the meme on stage still waits for: their rating, and their guess
/// where the authors are guessed. Disconnected ones too, until the host
/// removes them (#225); nobody rates or guesses the own meme.
List<String> memeVoteWaitsFor(GameState game, MemeState meme) => [
  if (meme.currentAuthorId != null)
    for (final id in meme.assignments.keys)
      if (game.players.containsKey(id) && !meme.doneWithStage(id)) id,
];

/// The best meme of each of [players] in the rounds played: the most likes
/// minus dislikes, then the most likes, then the newer one. Meme Buddys count
/// nothing here. An empty template, handed in when the time ran out, is no
/// meme.
List<MemeFinalist> memeFinalists(MemeState meme, Iterable<String> players) {
  final best = <String, (int, MemeResult)>{};
  for (final (index, round) in meme.history.indexed) {
    for (final result in round) {
      if (_isUntouched(result.entry, meme.templates)) continue;
      final known = best[result.authorId]?.$2;
      if (known == null || _compare(result, known) >= 0) {
        best[result.authorId] = (index + 1, result);
      }
    }
  }
  return [
    for (final player in players)
      if (best[player] case (final round, _)?)
        MemeFinalist(round: round, authorId: player),
  ];
}

/// Like [MemeEntry.isUntouched] for a settled round, where the entry carries
/// the crop of its template.
bool _isUntouched(MemeEntry entry, Map<String, MemeImage> templates) {
  final plain = entry.withCrop(null);
  return plain.isUntouched &&
      entry.cropOn(null) == plain.cropOn(templates[entry.imageId]);
}

int _compare(MemeResult a, MemeResult b) {
  final net = (a.likes - a.dislikes).compareTo(b.likes - b.dislikes);
  return net != 0 ? net : a.likes.compareTo(b.likes);
}

/// The memes of the finale that follows now, or none: the host wants one, all
/// rounds are played, and somebody has a choice. Two players alone have none,
/// each could only pick the other.
List<MemeFinalist> memeFinaleAhead(GameState game) {
  final meme = game.meme;
  if (meme == null ||
      !meme.playsFinale ||
      meme.finale != null ||
      meme.phase != MemePhase.roundResult ||
      meme.round < meme.rounds) {
    return const [];
  }
  final memes = memeFinalists(meme, game.orderedPlayerIds);
  final authors = {for (final finalist in memes) finalist.authorId};
  final somebodyChooses = memeEligiblePlayers(
    game,
    meme,
  ).any((id) => authors.length - (authors.contains(id) ? 1 : 0) >= 2);
  return somebodyChooses ? memes : const [];
}

/// Players the vote of the finale still waits for: disconnected ones too,
/// until the host removes them, but nobody who has no meme to pick.
List<String> memeFinaleWaitsFor(GameState game, MemeState meme) => [
  if (meme.finale case final finale?)
    for (final id in memeEligiblePlayers(game, meme))
      if (!finale.votes.containsKey(id) &&
          finale.memes.any((other) => other.authorId != id))
        id,
];
