/// One lobby, several quizzes (#141, #143): after a game the host starts the
/// next quiz without a new room. Players, teams and the session settings go
/// over to the next game ([LobbyCarry]); the overall standing of the lobby
/// ([LobbyTotals]) grows with every finished game.
///
/// Different formats score very differently (a Meme-Party round gives a few
/// points, a quiz hundreds, poker counts chips), so the overall standing
/// counts places, not points: in a game with n participants the first gets n
/// points, the second n − 1 and so on (shared places share the points).
library;

import 'package:equatable/equatable.dart';

import 'color_vision.dart';
import 'game_state.dart';
import 'json.dart';
import 'look_style.dart';
import 'player.dart';
import 'social.dart';
import 'standings.dart';
import 'team.dart';

/// The overall standing of a lobby across its games.
final class LobbyTotals extends Equatable {
  const LobbyTotals({
    this.games = const [],
    this.playerPoints = const {},
    this.teamPoints = const {},
  });

  /// Restores totals from [json].
  factory LobbyTotals.fromJson(JsonMap json) => LobbyTotals(
    games: json.readStringList('games'),
    playerPoints: _ints(json['playerPoints']),
    teamPoints: _ints(json['teamPoints']),
  );

  static Map<String, int> _ints(Object? value) => value is Map
      ? {
          for (final MapEntry(:key, :value) in value.entries)
            key as String: (value as num).toInt(),
        }
      : const {};

  /// Names of the finished games, oldest first.
  final List<String> games;

  /// Place points per player id.
  final Map<String, int> playerPoints;

  /// Place points per team id (team games only).
  final Map<String, int> teamPoints;

  bool get isEmpty => games.isEmpty;

  /// These totals with the result of the finished [game] called [name].
  LobbyTotals plus(GameState game, String name) {
    final players = {...playerPoints};
    final teams = {...teamPoints};
    final rankedPlayers = rankPlayers(game);
    final teamGame = game.mode is TeamMode && game.teams.isNotEmpty;
    if (teamGame) {
      final rankedTeams = rankTeams(game);
      final count = rankedTeams.length;
      final teamPointsOfGame = {
        for (final (team, place) in rankedTeams) team.id: count - place + 1,
      };
      teamPointsOfGame.forEach((id, points) {
        teams[id] = (teams[id] ?? 0) + points;
      });
      // Every member gets the points of the team it played for.
      for (final (player, _) in rankedPlayers) {
        final points = teamPointsOfGame[player.teamId];
        if (points != null) {
          players[player.id] = (players[player.id] ?? 0) + points;
        }
      }
    } else {
      final count = rankedPlayers.length;
      for (final (player, place) in rankedPlayers) {
        players[player.id] = (players[player.id] ?? 0) + count - place + 1;
      }
    }
    return LobbyTotals(
      games: [...games, name],
      playerPoints: players,
      teamPoints: teams,
    );
  }

  /// The players of [game] by overall standing, best first, with place.
  List<(Player, int, int)> rankedPlayers(GameState game) => [
    for (final (player, place) in rankEntries(
      game.players.values.where((p) => playerPoints.containsKey(p.id)),
      (a, b) => (playerPoints[b.id] ?? 0).compareTo(playerPoints[a.id] ?? 0),
      tieBreak: (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    ))
      (player, place, playerPoints[player.id] ?? 0),
  ];

  /// The teams of [game] by overall standing, best first, with place.
  List<(Team, int, int)> rankedTeams(GameState game) => [
    for (final (team, place) in rankEntries(
      game.teams.values.where((t) => teamPoints.containsKey(t.id)),
      (a, b) => (teamPoints[b.id] ?? 0).compareTo(teamPoints[a.id] ?? 0),
      tieBreak: (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    ))
      (team, place, teamPoints[team.id] ?? 0),
  ];

  /// Serializes the totals.
  JsonMap toJson() => {
    'games': games,
    'playerPoints': playerPoints,
    if (teamPoints.isNotEmpty) 'teamPoints': teamPoints,
  };

  @override
  List<Object?> get props => [games, playerPoints, teamPoints];
}

/// What goes over from one game of a lobby to the next: the people, their
/// teams, the host's session settings and the overall standing. The quiz,
/// scores, rounds and format state start fresh.
final class LobbyCarry {
  const LobbyCarry({
    required this.players,
    required this.teams,
    required this.totals,
    this.resumeTokenHashes = const {},
    this.chatEnabled = true,
    this.chatOnTv = false,
    this.teamChat = true,
    this.showAwards = true,
    this.reactionPolicy = ReactionPolicy.betweenQuestions,
    this.tvSounds = true,
    this.tvLight = false,
    this.tvColorVision = ColorVision.off,
    this.lookStyle = LookStyle.quizStandard,
    this.allowTeamRename = true,
    this.allowTeamCreation = true,
    this.mutedPlayerIds = const {},
  });

  /// The lobby after [game] called [quizName]: a finished game counts for
  /// the overall standing, an unfinished one does not.
  factory LobbyCarry.after(
    GameState game, {
    required String quizName,
    Map<String, String> resumeTokenHashes = const {},
  }) => LobbyCarry(
    players: {
      for (final player in game.players.values)
        player.id: Player(
          id: player.id,
          name: player.name,
          teamId: player.teamId,
          isConnected: player.isConnected,
          clockOffsetMicros: player.clockOffsetMicros,
          roundTripMicros: player.roundTripMicros,
        ),
    },
    teams: game.teams,
    totals: game.isFinished
        ? game.lobbyTotals.plus(game, quizName)
        : game.lobbyTotals,
    resumeTokenHashes: resumeTokenHashes,
    chatEnabled: game.chatEnabled,
    chatOnTv: game.chatOnTv,
    teamChat: game.teamChat,
    showAwards: game.showAwards,
    reactionPolicy: game.reactionPolicy,
    tvSounds: game.tvSounds,
    tvLight: game.tvLight,
    tvColorVision: game.tvColorVision,
    lookStyle: game.lookStyle,
    allowTeamRename: game.allowTeamRename,
    allowTeamCreation: game.allowTeamCreation,
    mutedPlayerIds: game.mutedPlayerIds,
  );

  final Map<String, Player> players;
  final Map<String, Team> teams;
  final LobbyTotals totals;

  /// Resume tokens of the players, so a reconnect works in the next game.
  final Map<String, String> resumeTokenHashes;
  final bool chatEnabled;
  final bool chatOnTv;
  final bool teamChat;
  final bool showAwards;
  final ReactionPolicy reactionPolicy;
  final bool tvSounds;
  final bool tvLight;
  final ColorVision tvColorVision;
  final LookStyle lookStyle;
  final bool allowTeamRename;
  final bool allowTeamCreation;
  final Set<String> mutedPlayerIds;

  /// The teams the next game is played with: the lobby's teams when it has
  /// some and the next quiz is a team quiz (or has teams of its own), the
  /// quiz's teams when the lobby had none; no teams for a solo quiz.
  Map<String, Team> teamsFor(
    Map<String, Team> quizTeams, {
    required bool teamQuiz,
  }) {
    if (!teamQuiz) return const {};
    return teams.isNotEmpty ? teams : quizTeams;
  }

  /// The players of the next game with [teams]: a team they belonged to that
  /// is gone leaves them without one (the host or the player picks anew).
  Map<String, Player> playersFor(Map<String, Team> teams) => {
    for (final player in players.values)
      player.id: teams.containsKey(player.teamId)
          ? player
          : Player(
              id: player.id,
              name: player.name,
              isConnected: player.isConnected,
              clockOffsetMicros: player.clockOffsetMicros,
              roundTripMicros: player.roundTripMicros,
            ),
  };
}
