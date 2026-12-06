/// "Knock-out" format (quiz schema 21, #102): every team starts with a number
/// of lives; a miss costs one, the last team in the game wins.
library;

import 'package:equatable/equatable.dart';

import 'json.dart';

/// Live bookkeeping of a knock-out session, keyed by participant id (the
/// team in a team game, the player otherwise). Nothing in it is secret.
final class KnockoutState extends Equatable {
  /// Creates the state; participants without an entry have [startingLives].
  const KnockoutState({
    required this.startingLives,
    this.lives = const {},
    this.eliminations = const {},
    this.settledRounds = const {},
    this.suddenDeaths = 0,
  });

  /// Restores the state from [json].
  factory KnockoutState.fromJson(JsonMap json) => KnockoutState(
    startingLives: json.readInt('startingLives'),
    lives: json.readIntMap('lives'),
    eliminations: json.readIntMap('eliminations'),
    settledRounds: {
      for (final value in json.readList('settledRounds', (v) => v))
        (value as num).toInt(),
    },
    suddenDeaths: json.readIntOrNull('suddenDeaths') ?? 0,
  );

  /// Lives every participant starts with (also participants that join late).
  final int startingLives;

  /// Lives left per participant; missing entries still have all lives.
  final Map<String, int> lives;

  /// Number of the played question after which a participant went out.
  final Map<String, int> eliminations;

  /// Rounds (`RoundState.startedAtHostMicros`) that were already settled, so
  /// that a question costs at most one life.
  final Set<int> settledRounds;

  /// How often all remaining participants missed at once (nobody went out).
  final int suddenDeaths;

  /// Lives left of [id].
  int livesOf(String id) => lives[id] ?? startingLives;

  /// Whether [id] is out of the game (it may still answer for fun).
  bool isOut(String id) => livesOf(id) <= 0;

  /// Participants of [ids] still in the game.
  List<String> remaining(Iterable<String> ids) => [
    for (final id in ids)
      if (!isOut(id)) id,
  ];

  /// The winner: the last participant in the game, once two or more played.
  String? winnerOf(Iterable<String> ids) {
    final all = ids.toList();
    final left = remaining(all);
    return all.length > 1 && left.length == 1 ? left.single : null;
  }

  /// Settles the round started at [round]: every participant of [ids] that is
  /// still in the game and in [missed] loses a life. When this would put out
  /// every remaining participant, nobody goes out (sudden death: they keep
  /// their last life and play on). [question] is the number of the played
  /// question, recorded for participants that go out.
  KnockoutState settle({
    required int round,
    required Iterable<String> ids,
    required Set<String> missed,
    required int question,
  }) {
    if (settledRounds.contains(round)) return this;
    final alive = remaining(ids);
    final losing = [
      for (final id in alive)
        if (missed.contains(id)) id,
    ];
    final updated = {...lives};
    for (final id in losing) {
      updated[id] = livesOf(id) - 1;
    }
    final survivors = alive.where((id) => (updated[id] ?? startingLives) > 0);
    var sudden = suddenDeaths;
    if (alive.isNotEmpty && survivors.isEmpty) {
      for (final id in losing) {
        updated[id] = 1;
      }
      sudden++;
    }
    return KnockoutState(
      startingLives: startingLives,
      lives: updated,
      eliminations: {
        ...eliminations,
        for (final id in losing)
          if ((updated[id] ?? startingLives) <= 0) id: question,
      },
      settledRounds: {...settledRounds, round},
      suddenDeaths: sudden,
    );
  }

  /// [id] with [delta] lives more (host correction, never below 0). A
  /// participant that has lives again is back in the game.
  KnockoutState adjust(String id, int delta, {required int question}) {
    final value = livesOf(id) + delta;
    final next = value < 0 ? 0 : value;
    return KnockoutState(
      startingLives: startingLives,
      lives: {...lives, id: next},
      eliminations: {
        for (final entry in eliminations.entries)
          if (entry.key != id || next <= 0) entry.key: entry.value,
        if (next <= 0 && !eliminations.containsKey(id)) id: question,
      },
      settledRounds: settledRounds,
      suddenDeaths: suddenDeaths,
    );
  }

  /// A fresh state with the same rules.
  KnockoutState reset() => KnockoutState(startingLives: startingLives);

  /// Serializes the state.
  JsonMap toJson() => {
    'startingLives': startingLives,
    'lives': lives,
    'eliminations': eliminations,
    'settledRounds': settledRounds.toList(growable: false),
    'suddenDeaths': suddenDeaths,
  };

  @override
  List<Object?> get props => [
    startingLives,
    lives,
    eliminations,
    settledRounds,
    suddenDeaths,
  ];
}
