/// "Teams auslosen" (#166): how many teams, who takes part, and a preview to
/// shuffle until the host likes it. Nothing changes before "Übernehmen".
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/engine/quiz_engine_bloc.dart';
import '../../core/engine/team_draw.dart';
import '../../core/models/models.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';

/// Asks how to draw the teams of [game]; pops with the event to send.
class TeamDrawDialog extends StatefulWidget {
  /// Creates the dialog.
  const TeamDrawDialog({required this.game, this.random, super.key});

  final GameState game;

  /// The source of chance (tests).
  final math.Random? random;

  @override
  State<TeamDrawDialog> createState() => _TeamDrawDialogState();
}

class _TeamDrawDialogState extends State<TeamDrawDialog> {
  late final _random = widget.random ?? math.Random.secure();
  late final _players = [
    for (final id in widget.game.orderedPlayerIds) ?widget.game.players[id],
  ];
  late final _left = <String>{};
  late bool _keep = widget.game.teams.length > 1;
  bool _perTeam = false;
  late bool _balanced = _hasTotals;
  late int _number = _keep ? widget.game.teams.length : 2;
  List<List<String>> _groups = const [];

  bool get _hasTotals => widget.game.lobbyTotals.playerPoints.isNotEmpty;

  List<String> get _drawn => [
    for (final player in _players)
      if (!_left.contains(player.id)) player.id,
  ];

  int get _count => _perTeam ? teamCountFor(_drawn.length, _number) : _number;

  bool get _possible => _count >= 2 && _drawn.length >= _count;

  @override
  void initState() {
    super.initState();
    _shuffle();
  }

  void _shuffle() => _groups = _possible
      ? drawTeams(
          _drawn,
          _count,
          random: _random,
          strength: _balanced ? widget.game.lobbyTotals.playerPoints : null,
        )
      : const [];

  void _set(VoidCallback change) => setState(() {
    change();
    _shuffle();
  });

  /// The teams of the preview: existing ones first when they stay, then new
  /// ones in free colours with a free number.
  List<DrawnTeam> _teams(BuildContext context) {
    final kept = _keep ? widget.game.teams.values.toList() : const <Team>[];
    final names = {for (final team in kept) team.name.toLowerCase()};
    final colors = {for (final team in kept) team.colorValue};
    var number = 0;
    return [
      for (final (index, members) in _groups.indexed)
        if (index < kept.length)
          DrawnTeam(
            teamId: kept[index].id,
            name: kept[index].name,
            colorValue: kept[index].colorValue,
            playerIds: members,
          )
        else
          () {
            String name;
            do {
              name = context.tr('Team {0}', [++number]);
            } while (!names.add(name.toLowerCase()));
            final color = TeamColor.values.firstWhere(
              (color) => !colors.contains(color.argb),
              orElse: () => TeamColor.forIndex(index),
            );
            colors.add(color.argb);
            return DrawnTeam(
              name: name,
              colorValue: color.argb,
              playerIds: members,
            );
          }(),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final teams = _teams(context);
    final hasTeams = widget.game.teams.isNotEmpty;
    return AlertDialog(
      title: Text(context.tr('Teams auslosen')),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<bool>(
                segments: [
                  ButtonSegment(
                    value: false,
                    label: Text(context.tr('Anzahl Teams')),
                  ),
                  ButtonSegment(
                    value: true,
                    label: Text(context.tr('Spieler pro Team')),
                  ),
                ],
                selected: {_perTeam},
                onSelectionChanged: (value) =>
                    _set(() => _perTeam = value.single),
              ),
              const SizedBox(height: QuizmoSpace.sm),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton(
                    key: const ValueKey('draw-less'),
                    tooltip: context.tr('Weniger'),
                    onPressed: _number > (_perTeam ? 1 : 2)
                        ? () => _set(() => _number--)
                        : null,
                    icon: const Icon(Icons.remove),
                  ),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      '$_number',
                      key: const ValueKey('draw-number'),
                      style: theme.textTheme.headlineSmall,
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('draw-more'),
                    tooltip: context.tr('Mehr'),
                    onPressed: _number < math.max(2, _drawn.length)
                        ? () => _set(() => _number++)
                        : null,
                    icon: const Icon(Icons.add),
                  ),
                ],
              ),
              if (hasTeams)
                SwitchListTile(
                  key: const ValueKey('draw-keep'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(context.tr('Bestehende Teams behalten')),
                  subtitle: Text(
                    _keep
                        ? context.tr(
                            'Namen, Farben und Punkte bleiben. Fehlende Teams kommen dazu.',
                          )
                        : context.tr(
                            'Die bisherigen Teams werden gelöscht, samt Punkten bzw. Chips.',
                          ),
                  ),
                  value: _keep,
                  onChanged: (value) => _set(() => _keep = value),
                ),
              if (_hasTotals)
                SwitchListTile(
                  key: const ValueKey('draw-balanced'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(context.tr('Ausgeglichen')),
                  subtitle: Text(
                    context.tr(
                      'Starke und schwache Spieler werden verteilt, nach der Gesamtwertung dieser Lobby.',
                    ),
                  ),
                  value: _balanced,
                  onChanged: (value) => _set(() => _balanced = value),
                ),
              ExpansionTile(
                key: const ValueKey('draw-players'),
                tilePadding: EdgeInsets.zero,
                title: Text(
                  context.tr('Wer wird ausgelost? ({0} von {1})', [
                    _drawn.length,
                    _players.length,
                  ]),
                  style: theme.textTheme.titleSmall,
                ),
                children: [
                  for (final player in _players)
                    CheckboxListTile(
                      key: ValueKey('draw-player-${player.id}'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(player.name),
                      value: !_left.contains(player.id),
                      onChanged: (value) => _set(
                        () => value ?? false
                            ? _left.remove(player.id)
                            : _left.add(player.id),
                      ),
                    ),
                ],
              ),
              const Divider(),
              if (!_possible)
                Text(
                  context.tr(
                    'Dafür sind es zu wenige Spieler: mindestens zwei Teams mit je einer Person.',
                  ),
                  key: const ValueKey('draw-impossible'),
                )
              else ...[
                for (final team in teams)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: QuizmoSpace.xs,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Icon(
                            Icons.circle,
                            size: 12,
                            color: paintedTeamColor(context, team.colorValue),
                          ),
                        ),
                        const SizedBox(width: QuizmoSpace.sm),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                team.name,
                                style: theme.textTheme.titleSmall,
                              ),
                              Text(
                                [
                                  for (final id in team.playerIds)
                                    widget.game.players[id]?.name ?? id,
                                ].join(', '),
                                style: quiet,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                Align(
                  child: TextButton.icon(
                    key: const ValueKey('draw-shuffle'),
                    onPressed: () => _set(() {}),
                    icon: const Icon(Icons.shuffle),
                    label: Text(context.tr('Neu mischen')),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.tr('Abbrechen')),
        ),
        FilledButton(
          key: const ValueKey('draw-apply'),
          style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
          onPressed: _possible
              ? () => Navigator.pop(
                  context,
                  DrawTeamsEvent(teams, keepTeams: _keep),
                )
              : null,
          child: Text(context.tr('Übernehmen')),
        ),
      ],
    );
  }
}
