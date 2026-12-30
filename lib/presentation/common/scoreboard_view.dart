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
    this.compact = false,
    super.key,
  });

  /// The snapshot to render.
  final GameState game;

  /// Player rendered with an accent, typically "me".
  final String? highlightPlayerId;

  /// Maximum number of rows before the list is truncated.
  final int maxEntries;

  /// The short form below a question (#144): teams without their members, at
  /// most [maxEntries] rows of either, but always the own one, and how many
  /// are missing.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (game.poker != null) return _teams();
    return switch (game.mode) {
      TeamMode() => _teams(),
      SoloMode() => _PlayerStandings(
        game: game,
        highlightPlayerId: highlightPlayerId,
        maxEntries: maxEntries,
        compact: compact,
      ),
    };
  }

  Widget _teams() => _TeamStandings(
    game: game,
    highlightPlayerId: highlightPlayerId,
    maxEntries: compact ? maxEntries : null,
  );
}

/// The first [max] of [ranked] and, when it is further down, the [own] entry.
List<(T, int)> _shortList<T>(
  List<(T, int)> ranked,
  int max,
  bool Function(T entry) own,
) => [...ranked.take(max), ...ranked.skip(max).where((entry) => own(entry.$1))];

/// "+3 more" below a shortened list.
class _MoreRows extends StatelessWidget {
  const _MoreRows(this.count);

  final int count;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: QuizmoSpace.xs),
    child: Text(
      context.tr('+{0} more', [count]),
      style: Theme.of(context).textTheme.bodySmall,
    ),
  );
}

class _PlayerStandings extends StatelessWidget {
  const _PlayerStandings({
    required this.game,
    required this.highlightPlayerId,
    required this.maxEntries,
    required this.compact,
  });

  final GameState game;
  final String? highlightPlayerId;
  final int maxEntries;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final all = rankPlayers(game);
    final ranked = compact
        ? _shortList(all, maxEntries, (p) => p.id == highlightPlayerId)
        : all.take(maxEntries).toList();
    if (ranked.isEmpty) {
      return Text(
        context.tr("No scores yet."),
        style: theme.textTheme.bodySmall,
      );
    }
    final knockout = game.knockout != null;
    return Column(
      children: [
        // Ties share the better place, as on the TV.
        for (final (player, place) in ranked)
          _ScoreRow(
            rank: place,
            playerId: player.id,
            label: player.name,
            points: game.scores.scoreOf(player.id),
            isHighlighted: player.id == highlightPlayerId,
            accent: _teamColor(context, game, player.id),
            detail: knockout
                ? livesLabel(context.tr, game, player.id) ??
                      eliminationLabel(context.tr, game, player.id)
                : null,
          ),
        if (compact && all.length > ranked.length)
          _MoreRows(all.length - ranked.length),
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
  const _TeamStandings({
    required this.game,
    required this.highlightPlayerId,
    this.maxEntries,
  });

  final GameState game;
  final String? highlightPlayerId;

  /// Shortens the list and leaves out the members; `null` shows everything.
  final int? maxEntries;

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

    final all = rankTeams(game);
    final myTeamId = highlightPlayerId == null
        ? null
        : game.players[highlightPlayerId]?.teamId;
    final ranked = switch (maxEntries) {
      final max? => _shortList(all, max, (team) => team.id == myTeamId),
      null => all,
    };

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
          if (maxEntries == null)
            for (final player in game.players.values.where(
              (player) => player.teamId == team.id,
            ))
              Padding(
                padding: const EdgeInsets.only(
                  left: QuizmoSpace.xxxl,
                  bottom: 2,
                ),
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
          if (maxEntries == null) const SizedBox(height: QuizmoSpace.sm),
        ],
        if (all.length > ranked.length) _MoreRows(all.length - ranked.length),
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
