/// The finale of a Meme-Party (#245): the best meme of every player comes
/// back on stage, everybody picks one favourite, the winner is the "Meme des
/// Abends". Chosen by the host for the session, never part of the quiz.
library;

import 'dart:math' as math;

import 'package:equatable/equatable.dart';

import 'json.dart';

/// A meme in the finale: the result of [authorId] in round [round]. The meme
/// itself stays in the history of the party.
final class MemeFinalist extends Equatable {
  /// Creates a finalist.
  const MemeFinalist({required this.round, required this.authorId});

  /// Restores a finalist from [json].
  factory MemeFinalist.fromJson(JsonMap json) => MemeFinalist(
    round: json.readInt('round'),
    authorId: json.readString('author'),
  );

  /// The round the meme was made in, 1-based.
  final int round;
  final String authorId;

  /// Serializes the finalist.
  JsonMap toJson() => {'round': round, 'author': authorId};

  @override
  List<Object?> get props => [round, authorId];
}

/// The finale on stage, or how it ended.
final class MemeFinale extends Equatable {
  /// Creates the finale of [memes].
  const MemeFinale({
    required this.memes,
    this.step = 0,
    this.votes = const {},
    this.tally,
    this.points = 0,
  });

  /// Restores a finale from [json].
  factory MemeFinale.fromJson(JsonMap json) => MemeFinale(
    memes: json.readList('memes', MemeFinalist.fromJson),
    step: json.readInt('step'),
    votes: {
      for (final MapEntry(:key, :value) in json.readObject('votes').entries)
        key: value as String,
    },
    tally: switch (json.readObjectOrNull('tally')) {
      final JsonMap tally => {
        for (final MapEntry(:key, :value) in tally.entries) key: value as int,
      },
      null => null,
    },
    points: json.readIntOrNull('points') ?? 0,
  );

  /// Points the winner gets when the host lets the finale give points.
  static const defaultPoints = 10;

  /// The most points a finale can give.
  static const maxPoints = 1000;

  /// How long every one of [memes] memes is shown before the vote, in
  /// seconds. A big room sees each of them shorter, so the finale of thirty
  /// players takes two minutes and not four.
  static int showSeconds(int memes) => (120 ~/ math.max(1, memes)).clamp(3, 8);

  /// The memes in the order they are shown, one per player.
  final List<MemeFinalist> memes;

  /// The meme on stage; the number of [memes] once the vote runs.
  final int step;

  /// Who picked whose meme: voter → author. Guests see that somebody voted
  /// (an empty author) and only their own choice.
  final Map<String, String> votes;

  /// Votes of every meme by author once the finale is settled, else `null`.
  final Map<String, int>? tally;

  /// Points every winner got; 0 for the title alone.
  final int points;

  /// The authors with the most votes; several share the title. Nobody while
  /// the vote runs, or when nobody voted.
  List<String> get winners {
    final counts = tally ?? const <String, int>{};
    final best = counts.values.fold(0, math.max);
    return [
      for (final meme in memes)
        if (best > 0 && counts[meme.authorId] == best) meme.authorId,
    ];
  }

  /// Returns a copy with selected fields replaced.
  MemeFinale copyWith({
    List<MemeFinalist>? memes,
    int? step,
    Map<String, String>? votes,
    Map<String, int>? tally,
    int? points,
  }) => MemeFinale(
    memes: memes ?? this.memes,
    step: step ?? this.step,
    votes: votes ?? this.votes,
    tally: tally ?? this.tally,
    points: points ?? this.points,
  );

  /// The finale after the host merged player [source] into [target]. When
  /// both had a meme in it, the one of [target] stays and takes the votes of
  /// the other.
  MemeFinale withPlayerMerged(String source, String target) {
    String moved(String id) => id == source ? target : id;
    final counts = tally;
    final dropped = memes.any((meme) => meme.authorId == target)
        ? memes.indexWhere((meme) => meme.authorId == source)
        : -1;
    return copyWith(
      memes: [
        for (final (index, meme) in memes.indexed)
          if (index != dropped)
            MemeFinalist(round: meme.round, authorId: moved(meme.authorId)),
      ],
      step: dropped >= 0 && dropped < step ? step - 1 : step,
      votes: {
        for (final MapEntry(key: voter, value: author) in votes.entries)
          if ((voter != source || !votes.containsKey(target)) &&
              // Nobody votes for the own meme, not even like this.
              moved(voter) != moved(author))
            moved(voter): moved(author),
      },
      tally: counts == null
          ? null
          : {
              for (final id in counts.keys)
                if (id != source || !counts.containsKey(target))
                  moved(id): id == source || id == target
                      ? (counts[source] ?? 0) + (counts[target] ?? 0)
                      : counts[id]!,
            },
    );
  }

  /// The running finale with the memes of [players] only: the votes for the
  /// others are free again. [step] stays with the meme on stage, or moves to
  /// the one after it.
  MemeFinale keeping(Set<String> players) {
    if (memes.every((meme) => players.contains(meme.authorId))) return this;
    return copyWith(
      memes: [
        for (final meme in memes)
          if (players.contains(meme.authorId)) meme,
      ],
      step: memes
          .take(step)
          .where((meme) => players.contains(meme.authorId))
          .length,
      votes: {
        for (final MapEntry(key: voter, value: author) in votes.entries)
          if (players.contains(author)) voter: author,
      },
    );
  }

  /// What everybody may see: who voted, not for whom.
  MemeFinale forGuests() =>
      copyWith(votes: {for (final voter in votes.keys) voter: ''});

  /// What [playerId] may see: the own choice too.
  MemeFinale personalizedFor(String playerId) => copyWith(
    votes: {
      for (final voter in votes.keys) voter: '',
      playerId: ?votes[playerId],
    },
  );

  /// Serializes the finale.
  JsonMap toJson() => {
    'memes': [for (final meme in memes) meme.toJson()],
    'step': step,
    'votes': votes,
    'tally': ?tally,
    if (points != 0) 'points': points,
  };

  @override
  List<Object?> get props => [memes, step, votes, tally, points];
}
