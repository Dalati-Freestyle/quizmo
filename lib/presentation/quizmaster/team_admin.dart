/// Host administration of teams and players (#79): create, rename, recolour,
/// merge and delete teams, rename players. Part of the players panel, so the
/// host dashboard and the preview show the same controls.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/engine/quiz_engine_bloc.dart';
import '../../core/models/models.dart';
import '../common/palette_color_picker.dart';
import '../common/protocol_labels.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import 'team_draw_dialog.dart';

/// What the host may do with teams and players; the callbacks send the
/// engine events.
class TeamAdminActions {
  const TeamAdminActions({
    required this.onCreateTeam,
    required this.onRenameTeam,
    required this.onRecolorTeam,
    required this.onRemoveTeam,
    required this.onMergeTeams,
    required this.onRenamePlayer,
    required this.onDrawTeams,
    required this.onScoreAsTeams,
    required this.canRestructure,
    this.undoable,
    this.onUndo,
  });

  /// The last change that "Rückgängig" would take back, or `null`.
  final RosterChange? undoable;
  final VoidCallback? onUndo;

  final ValueChanged<String> onCreateTeam;
  final void Function(String teamId, String name) onRenameTeam;
  final void Function(String teamId, TeamColor color) onRecolorTeam;
  final void Function(String teamId, String? moveToTeamId) onRemoveTeam;
  final void Function(String sourceId, String targetId, bool addScores)
  onMergeTeams;
  final void Function(String playerId, String name) onRenamePlayer;
  final ValueChanged<DrawTeamsEvent> onDrawTeams;

  /// Switches from solo to team scoring.
  final VoidCallback onScoreAsTeams;

  /// Whether teams may be deleted or merged now (between questions only).
  final bool canRestructure;
}

/// The teams of the session with their admin menu and "Team anlegen".
class TeamAdminList extends StatelessWidget {
  const TeamAdminList({required this.game, required this.actions, super.key});

  final GameState game;
  final TeamAdminActions actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final poker = game.poker != null;
    return Column(
      key: const ValueKey('team-admin'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                context.tr("Teams ({0})", [game.teams.length]),
                style: theme.textTheme.titleSmall,
              ),
            ),
            TextButton.icon(
              key: const ValueKey('create-team'),
              onPressed: () async {
                final name = await showDisplayNameDialog(
                  context,
                  title: context.tr("Team anlegen"),
                  label: context.tr("Teamname"),
                );
                if (name != null) actions.onCreateTeam(name);
              },
              icon: const Icon(Icons.group_add_outlined),
              label: Text(context.tr("Team anlegen")),
            ),
          ],
        ),
        if (game.players.length > 1)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              key: const ValueKey('draw-teams'),
              onPressed: actions.canRestructure
                  ? () async {
                      final draw = await showDialog<DrawTeamsEvent>(
                        context: context,
                        builder: (_) => TeamDrawDialog(game: game),
                      );
                      if (draw != null) actions.onDrawTeams(draw);
                    }
                  : null,
              icon: const Icon(Icons.casino_outlined),
              label: Text(context.tr('Teams auslosen')),
            ),
          ),
        if (actions.undoable case final change? when actions.onUndo != null)
          Row(
            key: const ValueKey('roster-undo'),
            children: [
              Expanded(
                child: Text(
                  rosterChangeLine(change, context.tr),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              TextButton.icon(
                key: const ValueKey('roster-undo-button'),
                onPressed: actions.onUndo,
                icon: const Icon(Icons.undo),
                label: Text(context.tr('Rückgängig')),
              ),
            ],
          ),
        if (!actions.canRestructure && game.teams.length > 1)
          Text(
            context.tr(
              "Teams lassen sich nur zwischen den Fragen löschen oder zusammenlegen.",
            ),
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        if (game.mode is SoloMode && game.meme == null && game.teams.isNotEmpty)
          Column(
            key: const ValueKey('teams-scored-solo'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.tr(
                  "Gewertet wird gerade einzeln, nicht nach Teams. Wer kein Team hat, spielt bei der Teamwertung nicht mit.",
                ),
                style: theme.textTheme.bodySmall,
              ),
              TextButton.icon(
                key: const ValueKey('score-as-teams'),
                onPressed: actions.canRestructure
                    ? actions.onScoreAsTeams
                    : null,
                icon: const Icon(Icons.groups_outlined),
                label: Text(context.tr("Nach Teams werten")),
              ),
            ],
          ),
        for (final team in game.teams.values)
          Row(
            key: ValueKey('team-row-${team.id}'),
            children: [
              Icon(
                Icons.circle,
                size: 12,
                color: paintedTeamColor(context, team.colorValue),
              ),
              const SizedBox(width: QuizmoSpace.md),
              Expanded(
                child: Text(
                  team.name,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                context.tr(poker ? "{0} Chips" : "{0} Punkte", [
                  game.teamScores[team.id] ?? 0,
                ]),
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              PopupMenuButton<String>(
                key: ValueKey('team-menu-${team.id}'),
                tooltip: context.tr("Team verwalten"),
                onSelected: (action) => _onAction(context, team, action),
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'rename',
                    child: Text(context.tr("Umbenennen")),
                  ),
                  PopupMenuItem(
                    value: 'color',
                    child: Text(context.tr("Farbe ändern")),
                  ),
                  PopupMenuItem(
                    value: 'merge',
                    enabled: actions.canRestructure && game.teams.length > 1,
                    child: Text(context.tr("Mit anderem Team zusammenlegen")),
                  ),
                  PopupMenuItem(
                    value: 'remove',
                    enabled: actions.canRestructure,
                    child: Text(context.tr("Löschen")),
                  ),
                ],
              ),
            ],
          ),
      ],
    );
  }

  Future<void> _onAction(BuildContext context, Team team, String action) async {
    switch (action) {
      case 'rename':
        final name = await showDisplayNameDialog(
          context,
          title: context.tr("Team umbenennen"),
          label: context.tr("Teamname"),
          initial: team.name,
        );
        if (name != null) actions.onRenameTeam(team.id, name);
      case 'color':
        final color = await showDialog<TeamColor>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(context.tr("Farbe von {0}", [team.name])),
            content: PaletteColorPicker(
              selected: TeamColor.nearest(team.colorValue),
              onSelected: (color) => Navigator.pop(dialogContext, color),
            ),
          ),
        );
        if (color != null) actions.onRecolorTeam(team.id, color);
      case 'merge':
        final choice = await showDialog<(String, bool)>(
          context: context,
          builder: (_) => _MergeTeamsDialog(game: game, source: team),
        );
        if (choice case (final target, final add)) {
          actions.onMergeTeams(team.id, target, add);
        }
      case 'remove':
        final choice = await showDialog<_RemoveChoice>(
          context: context,
          builder: (_) => _RemoveTeamDialog(game: game, team: team),
        );
        if (choice != null) actions.onRemoveTeam(team.id, choice.moveTo);
    }
  }
}

/// Asks for a player or team name, checked like on the server.
Future<String?> showDisplayNameDialog(
  BuildContext context, {
  required String title,
  required String label,
  String initial = '',
}) => showDialog<String>(
  context: context,
  builder: (_) => _NameDialog(title: title, label: label, initial: initial),
);

class _NameDialog extends StatefulWidget {
  const _NameDialog({
    required this.title,
    required this.label,
    required this.initial,
  });

  final String title;
  final String label;
  final String initial;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final controller = TextEditingController(text: widget.initial);
  final form = GlobalKey<FormState>();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void _save() {
    if (form.currentState!.validate()) {
      Navigator.pop(context, cleanDisplayName(controller.text));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: Form(
      key: form,
      child: TextFormField(
        key: const ValueKey('display-name-field'),
        controller: controller,
        autofocus: true,
        maxLength: maxDisplayNameLength,
        decoration: InputDecoration(labelText: widget.label),
        validator: (value) =>
            switch (displayNameProblem(cleanDisplayName(value ?? ''))) {
              final problem? => context.tr(problem.message),
              null => null,
            },
        onFieldSubmitted: (_) => _save(),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.tr("Abbrechen")),
      ),
      FilledButton(onPressed: _save, child: Text(context.tr("Speichern"))),
    ],
  );
}

class _MergeTeamsDialog extends StatefulWidget {
  const _MergeTeamsDialog({required this.game, required this.source});

  final GameState game;
  final Team source;

  @override
  State<_MergeTeamsDialog> createState() => _MergeTeamsDialogState();
}

class _MergeTeamsDialogState extends State<_MergeTeamsDialog> {
  String? target;
  bool add = true;

  @override
  Widget build(BuildContext context) {
    final game = widget.game;
    final chips = game.poker != null;
    final others = [
      for (final team in game.teams.values)
        if (team.id != widget.source.id) team,
    ];
    final targetName = game.teams[target]?.name ?? '…';
    return AlertDialog(
      title: Text(context.tr("„{0}“ zusammenlegen", [widget.source.name])),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.tr(
              "Alle Mitglieder wechseln in das gewählte Team, „{0}“ verschwindet. Gespielte Fragen bleiben im Protokoll.",
              [widget.source.name],
            ),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            key: const ValueKey('merge-target'),
            initialValue: target,
            isExpanded: true,
            decoration: InputDecoration(labelText: context.tr("In Team")),
            items: [
              for (final team in others)
                DropdownMenuItem(
                  value: team.id,
                  child: Text(team.name, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (id) => setState(() => target = id),
          ),
          const SizedBox(height: 12),
          RadioGroup<bool>(
            groupValue: add,
            onChanged: (value) => setState(() => add = value ?? true),
            child: Column(
              children: [
                RadioListTile<bool>(
                  key: const ValueKey('merge-add'),
                  value: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    chips
                        ? context.tr("Chips addieren ({0} + {1})", [
                            game.teamScores[widget.source.id] ?? 0,
                            game.teamScores[target] ?? 0,
                          ])
                        : context.tr("Punkte addieren ({0} + {1})", [
                            game.teamScores[widget.source.id] ?? 0,
                            game.teamScores[target] ?? 0,
                          ]),
                  ),
                ),
                RadioListTile<bool>(
                  key: const ValueKey('merge-keep'),
                  value: false,
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    context.tr("Nur den Stand von „{0}“ behalten", [
                      targetName,
                    ]),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.tr("Abbrechen")),
        ),
        FilledButton(
          key: const ValueKey('merge-confirm'),
          onPressed: target == null
              ? null
              : () => Navigator.pop(context, (target!, add)),
          child: Text(context.tr("Zusammenlegen")),
        ),
      ],
    );
  }
}

final class _RemoveChoice {
  const _RemoveChoice(this.moveTo);
  final String? moveTo;
}

class _RemoveTeamDialog extends StatefulWidget {
  const _RemoveTeamDialog({required this.game, required this.team});

  final GameState game;
  final Team team;

  @override
  State<_RemoveTeamDialog> createState() => _RemoveTeamDialogState();
}

class _RemoveTeamDialogState extends State<_RemoveTeamDialog> {
  String moveTo = '';

  @override
  Widget build(BuildContext context) {
    final game = widget.game;
    final members = [
      for (final player in game.players.values)
        if (player.teamId == widget.team.id) player,
    ];
    // In Pokerchips everybody plays in a team.
    final needsTeam = game.poker != null && members.isNotEmpty;
    final others = [
      for (final team in game.teams.values)
        if (team.id != widget.team.id) team,
    ];
    return AlertDialog(
      title: Text(context.tr("„{0}“ löschen", [widget.team.name])),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.tr(
              "Punkte bzw. Chips und Joker des Teams gehen verloren. Gespielte Fragen bleiben im Protokoll.",
            ),
          ),
          if (members.isNotEmpty) ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: const ValueKey('remove-move-to'),
              initialValue: moveTo,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: context.tr("Mitglieder ({0}) wechseln zu", [
                  members.length,
                ]),
              ),
              items: [
                if (!needsTeam)
                  DropdownMenuItem(value: '', child: Text(context.tr("Solo"))),
                for (final team in others)
                  DropdownMenuItem(
                    value: team.id,
                    child: Text(team.name, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (id) => setState(() => moveTo = id ?? ''),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.tr("Abbrechen")),
        ),
        FilledButton(
          key: const ValueKey('remove-confirm'),
          onPressed: needsTeam && moveTo.isEmpty
              ? null
              : () => Navigator.pop(
                  context,
                  _RemoveChoice(moveTo.isEmpty ? null : moveTo),
                ),
          child: Text(context.tr("Löschen")),
        ),
      ],
    );
  }
}
