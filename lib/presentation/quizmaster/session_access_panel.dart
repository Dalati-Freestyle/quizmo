import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/engine/session_access.dart';
import '../common/adaptive_layout.dart';
import '../common/circus.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';

/// "Team: Füchse", "Neues Team: Füchse" or "Solo" for a join request.
String admissionTeamLabel(BuildContext context, Admission request) =>
    switch (request.teamName) {
      null => context.tr('Solo'),
      final team when request.newTeam => context.tr('Neues Team: {0}', [team]),
      final team => context.tr('Team: {0}', [team]),
    };

class SessionAccessPanel extends StatefulWidget {
  const SessionAccessPanel({required this.access, super.key});
  final SessionAccess access;

  @override
  State<SessionAccessPanel> createState() => _SessionAccessPanelState();
}

class _SessionAccessPanelState extends State<SessionAccessPanel> {
  final _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  /// The explanations: needed once, never while the show runs, so they are
  /// small and muted below the controls they belong to.
  Widget _note(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(top: QuizmoSpace.xs),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodySmall
          ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );

  @override
  Widget build(
    BuildContext context,
  ) => BlocBuilder<SessionAccess, SessionAccessState>(
    bloc: widget.access,
    builder: (context, state) => PanelCard(
      title: context.tr('Session access'),
      icon: Icons.admin_panel_settings_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(context.tr('Lock new joins')),
            subtitle: Text(
              context.tr(
                'Admitted players can still reconnect with their resume token.',
              ),
            ),
            value: state.locked,
            onChanged: (value) => widget.access.configure(locked: value),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(context.tr('Approve new participants')),
            value: state.requireApproval,
            onChanged: (value) =>
                widget.access.configure(requireApproval: value),
          ),
          const SizedBox(height: QuizmoSpace.sm),
          // The join code is the ticket into the session: state and field on
          // the ticket, setting and removing it on the stub.
          TicketCard(
            stubExtent: 24 + MediaQuery.textScalerOf(context).scale(48),
            color: Theme.of(context).colorScheme.surfaceContainerHigh,
            padding: const EdgeInsets.symmetric(
              horizontal: QuizmoSpace.md,
              vertical: QuizmoSpace.md,
            ),
            stub: Wrap(
              spacing: QuizmoSpace.sm,
              runSpacing: QuizmoSpace.xs,
              children: [
                OutlinedButton(
                  onPressed: _code.text.length < 6
                      ? null
                      : () {
                          widget.access.configure(code: _code.text);
                          _code.clear();
                          setState(() {});
                        },
                  child: Text(context.tr('Set join code')),
                ),
                if (state.codeHash != null)
                  TextButton(
                    onPressed: () => widget.access.configure(code: ''),
                    child: Text(context.tr('Remove join code')),
                  ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Icon, text and colour say whether a code protects the session.
                Row(
                  children: [
                    Icon(
                      state.codeHash == null ? Icons.lock_open : Icons.lock,
                      size: 18,
                      color: state.codeHash == null
                          ? Theme.of(context).colorScheme.onSurfaceVariant
                          : QuizmoColors.of(context).success,
                    ),
                    const SizedBox(width: QuizmoSpace.sm),
                    Expanded(
                      child: Text(
                        context.tr(
                          state.codeHash == null
                              ? 'No join code required.'
                              : 'Join code enabled.',
                        ),
                        style: Theme.of(context).textTheme.bodyMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: QuizmoSpace.sm),
                TextField(
                  controller: _code,
                  obscureText: true,
                  enableSuggestions: false,
                  autocorrect: false,
                  maxLength: 64,
                  decoration: InputDecoration(
                    labelText: context.tr('New join code (6 to 64 characters)'),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ],
            ),
          ),
          const SizedBox(height: QuizmoSpace.sm),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(context.tr('Allow spectators')),
            value: state.allowSpectators,
            onChanged: (value) =>
                widget.access.configure(allowSpectators: value),
          ),
          // The fine print stays one tap away instead of filling the panel.
          Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              key: const ValueKey('session-access-notes'),
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: QuizmoSpace.sm),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              leading: const Icon(Icons.info_outline),
              title: Text(
                context.tr('How access works'),
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              children: [
                _note(
                  context,
                  context.tr(
                    'Spectators need the join code, but no approval. The lobby lock only affects players. Disabling spectators or changing the code disconnects existing TVs.',
                  ),
                ),
                _note(
                  context,
                  context.tr(
                    'Remove invalidates the resume token; a new admission is possible. Ban excludes the known identity for this session. Without accounts, another browser or device cannot be reliably recognized.',
                  ),
                ),
                _note(
                  context,
                  context.tr(
                    'Keep invitation links, join codes and resume tokens confidential.',
                  ),
                ),
              ],
            ),
          ),
          if (state.bannedPlayerIds.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: QuizmoSpace.sm),
              child: Row(
                children: [
                  Icon(
                    Icons.block,
                    size: 18,
                    color: Theme.of(context).colorScheme.error,
                  ),
                  const SizedBox(width: QuizmoSpace.sm),
                  Expanded(
                    child: Text(
                      context.tr('Banned identities: {0}', [
                        state.bannedPlayerIds.length,
                      ]),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: QuizmoSpace.md),
          const Divider(),
          const SizedBox(height: QuizmoSpace.md),
          Text(
            context.tr('Waiting for approval'),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          if (!state.requests.values.any(
            (r) => r.decision == AdmissionDecision.waiting,
          ))
            _note(context, context.tr('No pending requests.')),
          for (final entry in state.requests.entries)
            if (entry.value.decision == AdmissionDecision.waiting)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.person_add_alt_1),
                title: Text(
                  entry.value.name,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text(admissionTeamLabel(context, entry.value)),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton.outlined(
                      tooltip: context.tr('Reject'),
                      icon: const Icon(Icons.close),
                      onPressed: () =>
                          widget.access.decide(entry.key, approve: false),
                    ),
                    const SizedBox(width: QuizmoSpace.xs),
                    IconButton.filled(
                      tooltip: context.tr('Approve'),
                      icon: const Icon(Icons.check),
                      onPressed: state.locked
                          ? null
                          : () =>
                                widget.access.decide(entry.key, approve: true),
                    ),
                  ],
                ),
              ),
        ],
      ),
    ),
  );
}
