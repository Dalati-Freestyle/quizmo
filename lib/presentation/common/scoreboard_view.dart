/// Shared score rendering for the host dashboard and the player screen.
library;

import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';

import '../../core/models/models.dart';
import 'elimination_label.dart';
import 'player_avatar.dart';
import 'quizmo_theme.dart';

/// Renders solo or team standings, depending on [GameState.mode].
///
/// The aggregation is a pure domain concern, so this widget only decides *how*
/// to paint what `ScoreState` already computed.
class ScoreboardView extends StatelessWidget {
  /// Creates a scoreboard for [game].
  const ScoreboardView({
    required this.game,
    this.highlightPlayerId,
    this.maxEntries = 12,
    super.key,
  });

  /// The snapshot to render.
  final GameState game;

  /// Player rendered with an accent, typically "me".
  final String? highlightPlayerId;

  /// Maximum number of rows before the list is truncated.
  final int maxEntries;

  @override
  Widget build(BuildContext context) {
    if (game.poker != null) {
      return _TeamStandings(game: game, highlightPlayerId: highlightPlayerId);
    }
    return switch (game.mode) {
      TeamMode() => _TeamStandings(
        game: game,
        highlightPlayerId: highlightPlayerId,
      ),
      SoloMode() => _PlayerStandings(
        game: game,
        highlightPlayerId: highlightPlayerId,
        maxEntries: maxEntries,
      ),
    };
  }
}

class _PlayerStandings extends StatelessWidget {
  const _PlayerStandings({
    required this.game,
    required this.highlightPlayerId,
    required this.maxEntries,
  });

  final GameState game;
  final String? highlightPlayerId;
  final int maxEntries;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (game.knockout != null) {
      return Column(
        children: [
          for (final (player, place) in rankPlayers(game).take(maxEntries))
            _ScoreRow(
              rank: place,
              playerId: player.id,
              label: player.name,
              points: game.scores.scoreOf(player.id),
              isHighlighted: player.id == highlightPlayerId,
              accent: _teamColor(context, game, player.id),
              detail:
                  livesLabel(context.tr, game, player.id) ??
                  eliminationLabel(context.tr, game, player.id),
            ),
        ],
      );
    }
    final ranking = game.scores.ranking
        .where((entry) => game.players.containsKey(entry.key))
        .take(maxEntries)
        .toList(growable: false);

    if (ranking.isEmpty) {
      return Text(
        context.tr("No scores yet."),
        style: theme.textTheme.bodySmall,
      );
    }

    return Column(
      children: [
        for (var index = 0; index < ranking.length; index++)
          _ScoreRow(
            rank: index + 1,
            playerId: ranking[index].key,
            label: game.players[ranking[index].key]?.name ?? ranking[index].key,
            points: ranking[index].value,
            isHighlighted: ranking[index].key == highlightPlayerId,
            accent: _teamColor(context, game, ranking[index].key),
          ),
      ],
    );
  }

  Color? _teamColor(BuildContext context, GameState game, String playerId) {
    final teamId = game.players[playerId]?.teamId;
    final team = teamId == null ? null : game.teams[teamId];
    return team == null ? null : paintedTeamColor(context, team.colorValue);
  }
}

class _TeamStandings extends StatelessWidget {
  const _TeamStandings({required this.game, required this.highlightPlayerId});

  final GameState game;
  final String? highlightPlayerId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final totals = game.teamScores;
    if (game.teams.isEmpty) {
      return Text(
        context.tr("No teams configured."),
        style: theme.textTheme.bodySmall,
      );
    }

    final ranked = rankTeams(game);
    final myTeamId = highlightPlayerId == null
        ? null
        : game.players[highlightPlayerId]?.teamId;

    return Column(
      children: [
        for (final (team, place) in ranked) ...[
          _ScoreRow(
            key: ValueKey('score-${team.id}'),
            rank: place,
            label: team.name,
            points: totals[team.id] ?? 0,
            isHighlighted: team.id == myTeamId,
            accent: paintedTeamColor(context, team.colorValue),
            detail: switch ([
              ?stakeLabel(context.tr, TeamStake.of(game, team.id)),
              ?livesLabel(context.tr, game, team.id),
              ?eliminationLabel(context.tr, game, team.id),
            ]) {
              final lines when lines.isEmpty => null,
              final lines => lines.join(' · '),
            },
          ),
          for (final player in game.players.values.where(
            (player) => player.teamId == team.id,
          ))
            Padding(
              padding: const EdgeInsets.only(left: QuizmoSpace.xxxl, bottom: 2),
              child: Row(
                children: [
                  PlayerAvatar(player.id, size: 20, gap: QuizmoSpace.xs),
                  Expanded(
                    child: Text(
                      player.name,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: player.isConnected
                            ? theme.colorScheme.onSurfaceVariant
                            : theme.colorScheme.outline,
                        fontWeight: player.id == highlightPlayerId
                            ? FontWeight.w700
                            : null,
                      ),
                    ),
                  ),
                  // Points belong to the team; members carry no score.
                ],
              ),
            ),
          const SizedBox(height: QuizmoSpace.sm),
        ],
      ],
    );
  }
}

/// "Einsatz 10", "Einsatz gesetzt", "setzt noch", "setzt aus", "nur Übung"
/// or "Einsatz 10 · +10" for [stake]; `null` without a poker question (#82).
String? stakeLabel(
  String Function(String key, [List<Object?> args]) tr,
  TeamStake stake,
) => switch (stake) {
  StakeNone() => null,
  StakePending() => tr('setzt noch'),
  StakeHidden() => tr('Einsatz gesetzt'),
  StakeSittingOut() => tr('setzt aus'),
  StakePractice() => tr('nur Übung'),
  StakeAmount(:final amount) => tr('Einsatz {0}', [amount]),
  StakeResult(:final amount, change: null) => tr('Einsatz {0}', [amount]),
  StakeResult(:final amount, change: final int change) => tr(
    'Einsatz {0} · {1}',
    [amount, change > 0 ? '+$change' : '$change'],
  ),
};

class _ScoreRow extends StatelessWidget {
  const _ScoreRow({
    super.key,
    required this.rank,
    required this.label,
    required this.points,
    required this.isHighlighted,
    this.accent,
    this.detail,
    this.playerId,
  });

  /// Whose picture goes before the name (#167); `null` for teams.
  final String? playerId;

  final int rank;
  final String label;
  final int points;
  final bool isHighlighted;
  final Color? accent;

  /// Small second line, such as when a poker team went out.
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // The leader carries the amber accent, but only once somebody scored.
    final leads = rank == 1 && points > 0;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 2),
      padding: const EdgeInsets.symmetric(
        horizontal: QuizmoSpace.sm,
        vertical: QuizmoSpace.sm,
      ),
      decoration: BoxDecoration(
        color: isHighlighted
            ? scheme.primaryContainer.withValues(alpha: 0.55)
            : scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(QuizmoRadius.sm),
        // The own row has an outline too, not only another fill.
        border: Border.all(
          color: isHighlighted ? scheme.primary : Colors.transparent,
          width: 1.5,
        ),
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (accent case final accent?) ...[
              Container(
                width: 4,
                decoration: BoxDecoration(
                  color: accent,
                  borderRadius: BorderRadius.circular(QuizmoRadius.pill),
                ),
              ),
              const SizedBox(width: QuizmoSpace.sm),
            ],
            Center(
              widthFactor: 1,
              child: Container(
                constraints: const BoxConstraints(minWidth: 28),
                padding: const EdgeInsets.symmetric(
                  horizontal: QuizmoSpace.xs,
                  vertical: 2,
                ),
                decoration: BoxDecoration(
                  color: leads ? scheme.tertiary : null,
                  borderRadius: BorderRadius.circular(QuizmoRadius.pill),
                ),
                child: Text(
                  '$rank.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: leads ? scheme.onTertiary : scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
            const SizedBox(width: QuizmoSpace.sm),
            Center(widthFactor: 1, child: PlayerAvatar(playerId, size: 28)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          label,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontWeight: isHighlighted
                                ? FontWeight.w800
                                : FontWeight.w600,
                          ),
                        ),
                      ),
                      if (isHighlighted) ...[
                        const SizedBox(width: QuizmoSpace.xs),
                        Icon(
                          Icons.person_pin_circle,
                          size: 16,
                          color: scheme.primary,
                        ),
                      ],
                    ],
                  ),
                  if (detail case final detail?)
                    Text(
                      detail,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: QuizmoSpace.sm),
            Center(
              widthFactor: 1,
              child: Text(
                '$points',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontSize: 20,
                  color: leads ? scheme.tertiary : null,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
