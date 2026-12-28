/// The overall standing of a lobby across its quizzes (#141, #143): place
/// points, so every format counts the same (see `LobbyTotals`).
library;

import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../l10n/app_localizations.dart';
import 'quizmo_theme.dart';

/// The best [maxRows] of [totals] for [game] (teams in a team game,
/// players otherwise), with a heading that says over how many quizzes.
class LobbyTotalsView extends StatelessWidget {
  const LobbyTotalsView({
    required this.game,
    required this.totals,
    this.maxRows = 8,
    this.scale = 1,
    this.highlightId,
    super.key,
  });

  final GameState game;
  final LobbyTotals totals;
  final int maxRows;

  /// 1 on phones and the dashboard, about 2 on the TV.
  final double scale;

  /// The own player (or team), marked in bold.
  final String? highlightId;

  @override
  Widget build(BuildContext context) {
    if (totals.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final teams = game.mode is TeamMode && totals.teamPoints.isNotEmpty;
    final rows = <(String, String, int, int)>[
      if (teams)
        for (final (team, place, points) in totals.rankedTeams(game))
          (team.id, team.name, place, points)
      else
        for (final (player, place, points) in totals.rankedPlayers(game))
          (player.id, player.name, place, points),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    final body = theme.textTheme.bodyLarge?.copyWith(fontSize: 16 * scale);
    return Semantics(
      container: true,
      child: Column(
        key: const ValueKey('lobby-totals'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            totals.games.length == 1
                ? context.tr('Gesamtwertung nach 1 Quiz')
                : context.tr('Gesamtwertung nach {0} Quizzen', [
                    totals.games.length,
                  ]),
            style: theme.textTheme.titleMedium?.copyWith(
              fontSize: 18 * scale,
              fontWeight: FontWeight.w700,
            ),
          ),
          Text(
            context.tr(
              'Platzpunkte: Wer gewinnt, bekommt so viele Punkte, wie mitspielen.',
            ),
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 13 * scale,
              color: scheme.onSurfaceVariant,
            ),
          ),
          SizedBox(height: QuizmoSpace.sm * scale),
          for (final (id, name, place, points) in rows.take(maxRows))
            Padding(
              padding: EdgeInsets.symmetric(vertical: 2 * scale),
              child: Row(
                children: [
                  SizedBox(
                    width: 36 * scale,
                    child: Text(
                      '$place.',
                      style: body?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      name,
                      overflow: TextOverflow.ellipsis,
                      style: body?.copyWith(
                        fontWeight: id == highlightId ? FontWeight.w800 : null,
                      ),
                    ),
                  ),
                  Text(
                    context.tr('{0} Pkt.', [points]),
                    style: body?.copyWith(
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
