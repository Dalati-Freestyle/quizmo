import 'package:material_ui/material_ui.dart';

import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';

import '../../core/models/display_name.dart';
import '../../core/models/team.dart';
import '../../core/protocol/messages.dart';

class TeamJoinView extends StatefulWidget {
  const TeamJoinView({
    required this.lobby,
    required this.onJoin,
    required this.onCreate,
    required this.onBack,
    this.busy = false,
    this.error,
    super.key,
  });

  final LobbySnapshotMessage lobby;
  final void Function(String? teamId, String code) onJoin;
  final void Function(String name, String code) onCreate;
  final VoidCallback onBack;
  final bool busy;
  final String? error;

  @override
  State<TeamJoinView> createState() => _TeamJoinViewState();
}

class _TeamJoinViewState extends State<TeamJoinView> {
  final _name = TextEditingController();
  final _code = TextEditingController();
  String? _teamId;

  @override
  void dispose() {
    _name.dispose();
    _code.dispose();
    super.dispose();
  }

  bool get _validName =>
      displayNameProblem(cleanDisplayName(_name.text)) == null;

  @override
  Widget build(BuildContext context) {
    final lobby = widget.lobby;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final selected = lobby.teams.containsKey(_teamId) ? _teamId : null;
    final name = _name.text.trim();
    const roomy = EdgeInsets.symmetric(
      horizontal: QuizmoSpace.lg,
      vertical: QuizmoSpace.lg,
    );
    final inputStyle = theme.textTheme.titleMedium?.copyWith(fontSize: 18);
    Widget dot(Team team) => Container(
      width: 12,
      height: 12,
      decoration: BoxDecoration(
        color: paintedTeamColor(context, team.colorValue),
        shape: BoxShape.circle,
      ),
    );
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(QuizmoSpace.xl),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                lobby.solo
                    ? context.tr("Mitspielen")
                    : context.tr("Team auswählen"),
                style: theme.textTheme.displaySmall,
              ),
              const SizedBox(height: QuizmoSpace.sm),
              Text(
                lobby.solo
                    ? context.tr("Hier spielen alle für sich, ohne Teams.")
                    : lobby.allowTeamCreation
                    ? context.tr(
                        "Tritt einem bestehenden Team bei oder erstelle dein eigenes.",
                      )
                    : context.tr("Tritt einem bestehenden Team bei."),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: QuizmoSpace.xl),
              if (lobby.locked)
                _Notice(
                  icon: Icons.lock_outline,
                  text: context.tr(
                    'The lobby is locked. Existing players can still reconnect.',
                  ),
                ),
              if (lobby.requireApproval)
                _Notice(
                  icon: Icons.how_to_reg_outlined,
                  text: context.tr('New participants need host approval.'),
                ),
              if (lobby.codeRequired)
                TextField(
                  controller: _code,
                  obscureText: true,
                  enableSuggestions: false,
                  autocorrect: false,
                  maxLength: 64,
                  style: inputStyle,
                  decoration: InputDecoration(
                    labelText: context.tr('Join code'),
                    prefixIcon: const Icon(Icons.key_outlined),
                    isDense: false,
                    contentPadding: roomy,
                  ),
                ),
              // The main path: pick a team, join.
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(QuizmoSpace.lg),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (lobby.teams.isEmpty && !lobby.solo)
                        Padding(
                          padding: const EdgeInsets.only(
                            bottom: QuizmoSpace.md,
                          ),
                          child: Text(
                            lobby.allowTeamCreation
                                ? context.tr("Es gibt noch keine Teams.")
                                : context.tr(
                                    "Es gibt noch keine Teams. Der Spielleiter muss erst Teams anlegen.",
                                  ),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      if (!lobby.solo)
                        DropdownButtonFormField<String>(
                          key: ValueKey(selected),
                          initialValue: selected,
                          isExpanded: true,
                          style: inputStyle,
                          decoration: InputDecoration(
                            labelText: context.tr("Team"),
                            isDense: false,
                            contentPadding: roomy,
                          ),
                          hint: Text(
                            lobby.requiresTeam
                                ? context.tr("Team wählen")
                                : context.tr("Solo"),
                          ),
                          items: [
                            if (!lobby.requiresTeam)
                              DropdownMenuItem(
                                value: '',
                                child: Text(context.tr("Solo")),
                              ),
                            for (final team in lobby.teams.values)
                              DropdownMenuItem(
                                value: team.id,
                                child: Row(
                                  children: [
                                    dot(team),
                                    const SizedBox(width: QuizmoSpace.md),
                                    Expanded(
                                      child: Text(
                                        team.name,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                          onChanged: widget.busy
                              ? null
                              : (id) => setState(
                                  () => _teamId = id == '' ? null : id,
                                ),
                        ),
                      if (!lobby.solo) const SizedBox(height: QuizmoSpace.lg),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(56),
                        ),
                        onPressed:
                            widget.busy ||
                                lobby.locked ||
                                (lobby.requiresTeam && selected == null)
                            ? null
                            : () => widget.onJoin(selected, _code.text),
                        child: Text(context.tr("Spiel beitreten")),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: QuizmoSpace.xl),
              if (lobby.solo)
                const SizedBox.shrink()
              else if (!lobby.allowTeamCreation)
                Text(
                  key: const ValueKey('team-creation-disabled'),
                  context.tr(
                    "Der Spielleiter hat das Erstellen neuer Teams ausgeschaltet.",
                  ),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                )
              else ...[
                // The second path stands apart and stays quieter.
                TextField(
                  controller: _name,
                  enabled: !widget.busy,
                  maxLength: maxDisplayNameLength,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(
                    labelText: context.tr("Neuer Teamname"),
                    prefixIcon: const Icon(Icons.group_add_outlined),
                    errorMaxLines: 3,
                    errorText: name.isEmpty
                        ? null
                        : switch (displayNameProblem(cleanDisplayName(name))) {
                            final problem? => context.tr(problem.message),
                            null => null,
                          },
                  ),
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) {
                    if (!widget.busy && !lobby.locked && _validName) {
                      widget.onCreate(cleanDisplayName(name), _code.text);
                    }
                  },
                ),
                const SizedBox(height: QuizmoSpace.xs),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                  onPressed: widget.busy || lobby.locked || !_validName
                      ? null
                      : () =>
                            widget.onCreate(cleanDisplayName(name), _code.text),
                  icon: const Icon(Icons.group_add_outlined),
                  label: Text(context.tr("Team erstellen und beitreten")),
                ),
              ],
              if (widget.busy) ...[
                const SizedBox(height: QuizmoSpace.lg),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: QuizmoSpace.md),
                    Flexible(
                      child: Text(
                        context.tr("Uhr synchronisieren und beitreten …"),
                      ),
                    ),
                  ],
                ),
              ],
              if (widget.error case final error?) ...[
                const SizedBox(height: QuizmoSpace.lg),
                Semantics(
                  liveRegion: true,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: scheme.errorContainer,
                      borderRadius: BorderRadius.circular(QuizmoRadius.md),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(QuizmoSpace.md),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.error_outline,
                            size: 20,
                            color: scheme.onErrorContainer,
                          ),
                          const SizedBox(width: QuizmoSpace.sm),
                          Expanded(
                            child: Text(
                              context.tr(error),
                              style: TextStyle(color: scheme.onErrorContainer),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: QuizmoSpace.sm),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
                  onPressed: widget.busy ? null : widget.onBack,
                  icon: const Icon(Icons.arrow_back),
                  label: Text(context.tr("Zurück")),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A condition of the lobby the guest should know before joining.
class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = QuizmoColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: QuizmoSpace.md),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.warningContainer,
          borderRadius: BorderRadius.circular(QuizmoRadius.md),
        ),
        child: Padding(
          padding: const EdgeInsets.all(QuizmoSpace.md),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 20, color: colors.onWarningContainer),
              const SizedBox(width: QuizmoSpace.sm),
              Expanded(
                child: Text(
                  text,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onWarningContainer,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<String?> showTeamNameDialog(BuildContext context, String name) =>
    showDialog<String>(
      context: context,
      builder: (_) => _TeamNameDialog(name: name),
    );

class _TeamNameDialog extends StatefulWidget {
  const _TeamNameDialog({required this.name});
  final String name;
  @override
  State<_TeamNameDialog> createState() => _TeamNameDialogState();
}

class _TeamNameDialogState extends State<_TeamNameDialog> {
  late final controller = TextEditingController(text: widget.name);
  final form = GlobalKey<FormState>();
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.tr("Team umbenennen")),
    content: Form(
      key: form,
      child: TextFormField(
        controller: controller,
        autofocus: true,
        maxLength: maxDisplayNameLength,
        decoration: InputDecoration(labelText: context.tr("Teamname")),
        validator: (value) => value == null || value.trim().isEmpty
            ? context.tr("Teamnamen eingeben")
            : switch (displayNameProblem(cleanDisplayName(value))) {
                final problem? => context.tr(problem.message),
                null => null,
              },
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.tr("Abbrechen")),
      ),
      FilledButton(
        onPressed: () {
          if (form.currentState!.validate()) {
            Navigator.pop(context, cleanDisplayName(controller.text));
          }
        },
        child: Text(context.tr("Speichern")),
      ),
    ],
  );
}
