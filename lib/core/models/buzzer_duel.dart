/// The duel that decides between presses of the same moment (#234).
library;

import 'package:equatable/equatable.dart';

import 'json.dart';
import 'warmup.dart';

/// Players who pressed at the same moment play a round by the rules of the
/// reaction game (#174); whoever is fastest has the floor. Public.
final class BuzzerDuel extends Equatable {
  /// Creates a duel.
  const BuzzerDuel({
    required this.playerIds,
    required this.signal,
    this.placed = const [],
    this.winnerId,
    this.byLot = false,
  });

  /// Restores the duel from [json].
  factory BuzzerDuel.fromJson(JsonMap json) => BuzzerDuel(
    playerIds: json.readStringList('playerIds'),
    signal: WarmupState.fromJson(json.readObject('signal')),
    placed: json['placed'] == null ? const [] : json.readStringList('placed'),
    winnerId: json.readStringOrNull('winnerId'),
    byLot: json.readBool('byLot', orElse: false),
  );

  /// Rounds at most; then the lot decides.
  static const maxRounds = 3;

  /// Who still plays for the floor.
  final List<String> playerIds;

  /// The current round: its number, its signal and the presses.
  final WarmupState signal;

  /// Who is decided already, best first: everybody once there is a winner,
  /// before that only those who dropped out in an earlier round.
  final List<String> placed;

  /// Who has the floor; `null` while the duel runs.
  final String? winnerId;

  /// Whether the lot decided.
  final bool byLot;

  /// Number of the round, from 1.
  int get round => signal.run;

  bool get isRunning => winnerId == null;

  /// Whether [playerId] may press now.
  bool isPlaying(String? playerId) => isRunning && playerIds.contains(playerId);

  /// The same duel with another [signal].
  BuzzerDuel withSignal(WarmupState signal) =>
      BuzzerDuel(playerIds: playerIds, signal: signal, placed: placed);

  /// Serializes the duel.
  JsonMap toJson() => {
    'playerIds': playerIds,
    'signal': signal.toJson(),
    if (placed.isNotEmpty) 'placed': placed,
    'winnerId': ?winnerId,
    if (byLot) 'byLot': true,
  };

  @override
  List<Object?> get props => [playerIds, signal, placed, winnerId, byLot];
}
