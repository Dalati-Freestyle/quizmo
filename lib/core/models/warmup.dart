/// A reaction game in the lobby (#174): while everybody joins, the devices
/// show a signal and the fastest press leads the board. It never counts, but
/// it tries out buzzer, clock sync and connection on the way.
library;

import 'package:equatable/equatable.dart';

import 'json.dart';
import 'standings.dart';

/// Where a run stands at a moment of the host clock.
enum WarmupPhase {
  /// The signal is still to come; a press now is a false start.
  waiting,

  /// The signal is on.
  go,

  /// The run is over.
  over,
}

/// The current run and the best times of the lobby. Public: the moment of the
/// signal travels ahead, so every device shows it at the same instant of the
/// host clock whatever its connection. Kept in memory only.
final class WarmupState extends Equatable {
  /// Creates the state.
  const WarmupState({
    required this.run,
    required this.signalAtMicros,
    this.times = const {},
    this.falseStarts = const {},
    this.unsynced = const {},
    this.best = const {},
  });

  /// Restores the state from [json].
  factory WarmupState.fromJson(JsonMap json) => WarmupState(
    run: json.readInt('run'),
    signalAtMicros: json.readInt('signalAtMicros'),
    times: json.readIntMap('times'),
    falseStarts: json.readStringList('falseStarts').toSet(),
    unsynced: json.readStringList('unsynced').toSet(),
    best: json.readIntMap('best'),
  );

  /// How long a signal waits for presses.
  static const window = Duration(seconds: 3);

  /// Nobody reacts faster: such a press was a guess, so a false start.
  static const fastest = Duration(milliseconds: 100);

  /// One-based number of the run.
  final int run;

  /// When the signal comes on, on the host clock.
  final int signalAtMicros;

  /// Reaction of every player in this run, in microseconds.
  final Map<String, int> times;

  /// Who pressed too early in this run.
  final Set<String> falseStarts;

  /// Who pressed without a synchronised clock: no time can be told.
  final Set<String> unsynced;

  /// The best reaction of every player over all runs.
  final Map<String, int> best;

  /// The phase at [nowMicros] of the host clock.
  WarmupPhase phaseAt(int nowMicros) => nowMicros < signalAtMicros
      ? WarmupPhase.waiting
      : nowMicros < signalAtMicros + window.inMicroseconds
      ? WarmupPhase.go
      : WarmupPhase.over;

  /// Whether [playerId] had the one press of this run.
  bool hasPressed(String? playerId) =>
      times.containsKey(playerId) ||
      falseStarts.contains(playerId) ||
      unsynced.contains(playerId);

  /// The best times with their places; equal times share one.
  List<(String, int, int)> get ranking => [
    for (final (id, place) in rankEntries(
      best.keys,
      (a, b) => best[a]!.compareTo(best[b]!),
      tieBreak: (a, b) => a.compareTo(b),
    ))
      (id, place, best[id]!),
  ];

  /// The state after a press of [playerId] at [atMicros] of the host clock
  /// (never the time it arrived); the same state when it does not count.
  WarmupState press(String playerId, int atMicros, {bool synced = true}) {
    if (hasPressed(playerId)) return this;
    if (!synced) return _copy(unsynced: {...unsynced, playerId});
    final reaction = atMicros - signalAtMicros;
    if (reaction >= window.inMicroseconds) return this;
    if (reaction < fastest.inMicroseconds) {
      return _copy(falseStarts: {...falseStarts, playerId});
    }
    final before = best[playerId];
    return _copy(
      times: {...times, playerId: reaction},
      best: {
        ...best,
        playerId: before == null || reaction < before ? reaction : before,
      },
    );
  }

  WarmupState _copy({
    Map<String, int>? times,
    Set<String>? falseStarts,
    Set<String>? unsynced,
    Map<String, int>? best,
  }) => WarmupState(
    run: run,
    signalAtMicros: signalAtMicros,
    times: times ?? this.times,
    falseStarts: falseStarts ?? this.falseStarts,
    unsynced: unsynced ?? this.unsynced,
    best: best ?? this.best,
  );

  /// Serializes the state.
  JsonMap toJson() => {
    'run': run,
    'signalAtMicros': signalAtMicros,
    'times': times,
    'falseStarts': falseStarts.toList(),
    'unsynced': unsynced.toList(),
    'best': best,
  };

  @override
  List<Object?> get props => [
    run,
    signalAtMicros,
    times,
    falseStarts,
    unsynced,
    best,
  ];
}
