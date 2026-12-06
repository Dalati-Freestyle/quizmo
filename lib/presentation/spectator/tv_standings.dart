/// View model of the TV leaderboard.
library;

import 'package:equatable/equatable.dart';

import '../../core/models/models.dart';

/// One row of the TV leaderboard.
final class TvStanding extends Equatable {
  /// Creates a leaderboard row.
  const TvStanding({
    required this.rank,
    required this.label,
    required this.points,
    this.colorValue,
    this.subtitle,
    this.eliminatedAt,
    this.isOnline = true,
    this.id,
    this.stake = const StakeNone(),
    this.lives,
  });

  /// Lives left in a knock-out session, `null` otherwise or when out.
  final int? lives;

  /// The poker stake of a team for the question on stage (public view).
  final TeamStake stake;

  /// One based position; ties share the better rank.
  final int rank;

  /// Player or team name.
  final String label;

  /// Total points.
  final int points;

  /// Optional team accent as 32 bit ARGB.
  final int? colorValue;

  /// Secondary line, for example the members of a team.
  final String? subtitle;

  /// Question a poker team went out at (0: unknown), `null` while it is in.
  final int? eliminatedAt;

  /// Whether the player (or any member of the team) is connected.
  final bool isOnline;
  final String? id;

  @override
  List<Object?> get props => [
    rank,
    label,
    points,
    colorValue,
    subtitle,
    eliminatedAt,
    isOnline,
    id,
    stake,
    lives,
  ];
}

/// The visible part of the leaderboard plus the number of cut-off rows.
final class TvStandings extends Equatable {
  /// Creates the leaderboard view model.
  const TvStandings({required this.entries, required this.hiddenCount});

  /// Rows that fit on screen.
  final List<TvStanding> entries;

  /// Rows that were truncated.
  final int hiddenCount;

  @override
  List<Object?> get props => [entries, hiddenCount];
}

/// Derives the leaderboard from [game], honouring [GameState.mode].
///
/// Solo mode ranks players, team mode ranks teams. A large display cannot
/// scroll, so at most [maxEntries] rows are returned and the rest is counted.
TvStandings buildTvStandings(GameState game, {int maxEntries = 8}) {
  final rows = game.poker != null
      ? _teamRows(game)
      : switch (game.mode) {
          SoloMode() => _playerRows(game),
          TeamMode() => _teamRows(game),
        };

  final visible = rows.take(maxEntries).toList(growable: false);
  return TvStandings(
    entries: visible,
    hiddenCount: rows.length - visible.length,
  );
}

List<TvStanding> _playerRows(GameState game) => [
  for (final (player, place) in rankPlayers(game))
    TvStanding(
      id: player.id,
      rank: place,
      label: player.name,
      points: game.scores.scoreOf(player.id),
      colorValue: switch (game.teams[player.teamId]) {
        final Team team => team.colorValue,
        null => null,
      },
      isOnline: player.isConnected,
      eliminatedAt: game.knockout == null ? null : game.eliminatedAt(player.id),
      lives: switch (game.knockout) {
        final knockout? when !knockout.isOut(player.id) => knockout.livesOf(
          player.id,
        ),
        _ => null,
      },
    ),
];

List<TvStanding> _teamRows(GameState game) {
  final totals = game.teamScores;
  return [
    for (final (team, place) in rankTeams(game))
      () {
        final members = game.players.values
            .where((player) => player.teamId == team.id)
            .toList(growable: false);
        return TvStanding(
          id: team.id,
          rank: place,
          label: team.name,
          points: totals[team.id] ?? 0,
          colorValue: team.colorValue,
          subtitle: members.isEmpty
              ? null
              : members.map((player) => player.name).join(' · '),
          isOnline: members.any((player) => player.isConnected),
          eliminatedAt: game.eliminatedAt(team.id),
          lives: switch (game.knockout) {
            final knockout? when !knockout.isOut(team.id) => knockout.livesOf(
              team.id,
            ),
            _ => null,
          },
          stake: TeamStake.of(game, team.id),
        );
      }(),
  ];
}
