/// Pops up join requests for the host (#80), over every host view.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../core/engine/session_access.dart';
import '../common/player_avatar.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import 'session_access_panel.dart';

/// Watches [access] and opens one dialog with all waiting join requests
/// whenever a new one arrives, whether or not the session access section is
/// visible. The dialog can be closed; a floating counter stays until every
/// request is decided and reopens it.
///
/// Shared by the host dashboard and the preview (through
/// `JeopardyPickConfirmation`), like `GradingHost`. Decisions go through
/// [SessionAccess.decide], as in the session access panel.
class AdmissionRequestHost extends StatefulWidget {
  const AdmissionRequestHost({
    required this.access,
    required this.child,
    super.key,
  });

  final SessionAccess access;
  final Widget child;

  @override
  State<AdmissionRequestHost> createState() => _AdmissionRequestHostState();
}

class _AdmissionRequestHostState extends State<AdmissionRequestHost> {
  StreamSubscription<SessionAccessState>? _subscription;
  final Set<String> _seen = {};
  bool _open = false;

  @override
  void initState() {
    super.initState();
    _subscription = widget.access.stream.listen((_) => _changed());
    WidgetsBinding.instance.addPostFrameCallback((_) => _changed());
  }

  @override
  void didUpdateWidget(AdmissionRequestHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.access != widget.access) {
      _subscription?.cancel();
      _subscription = widget.access.stream.listen((_) => _changed());
    }
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    final waiting = widget.access.waitingIds;
    final fresh = waiting.where(_seen.add).toList();
    setState(() {});
    if (fresh.isNotEmpty && !_open) {
      unawaited(SystemSound.play(SystemSoundType.alert));
      unawaited(_show());
    }
  }

  Future<void> _show() async {
    if (_open || !mounted || widget.access.waitingIds.isEmpty) return;
    _open = true;
    await showDialog<void>(
      context: context,
      builder: (_) => AdmissionRequestDialog(access: widget.access),
    );
    _open = false;
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.access.waitingIds.length;
    return Stack(
      children: [
        widget.child,
        if (count > 0 && !_open)
          PositionedDirectional(
            end: QuizmoSpace.lg,
            bottom: QuizmoSpace.lg,
            child: SafeArea(
              child: FloatingActionButton.extended(
                key: const ValueKey('admission-badge'),
                heroTag: 'admission-badge',
                onPressed: _show,
                icon: Badge.count(
                  count: count,
                  child: const Icon(Icons.person_add_alt_1),
                ),
                label: Text(context.tr('Beitrittsanfragen')),
              ),
            ),
          ),
      ],
    );
  }
}

/// All waiting join requests with "Zulassen" / "Ablehnen" each and
/// "Alle zulassen". Closes itself when nothing waits any more.
class AdmissionRequestDialog extends StatefulWidget {
  const AdmissionRequestDialog({required this.access, super.key});

  final SessionAccess access;

  @override
  State<AdmissionRequestDialog> createState() => _AdmissionRequestDialogState();
}

class _AdmissionRequestDialogState extends State<AdmissionRequestDialog> {
  bool _closing = false;

  SessionAccess get access => widget.access;

  @override
  Widget build(BuildContext context) => StreamBuilder<SessionAccessState>(
    stream: access.stream,
    initialData: access.state,
    builder: (context, snapshot) {
      final state = snapshot.data ?? access.state;
      final waiting = access.waitingIds;
      if (waiting.isEmpty && !_closing) {
        _closing = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) Navigator.of(context).pop();
        });
      }
      return AlertDialog(
        key: const ValueKey('admission-dialog'),
        title: Text(
          waiting.length == 1
              ? context.tr('Neue Beitrittsanfrage')
              : context.tr('{0} Beitrittsanfragen', [waiting.length]),
        ),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (state.locked)
                  Padding(
                    padding: const EdgeInsets.only(bottom: QuizmoSpace.sm),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.lock_outline,
                          size: 20,
                          color: QuizmoColors.of(context).warning,
                        ),
                        const SizedBox(width: QuizmoSpace.sm),
                        Expanded(
                          child: Text(
                            context.tr(
                              'Die Lobby ist gesperrt. Entsperre sie, um Spieler zuzulassen.',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                // Name large, then two wide buttons: decided in one glance
                // and one tap, also on a phone.
                for (final id in waiting)
                  Padding(
                    key: ValueKey('admission-$id'),
                    padding: const EdgeInsets.symmetric(
                      vertical: QuizmoSpace.sm,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            if (state.requests[id]!.avatar case final avatar?)
                              Padding(
                                padding: const EdgeInsets.only(
                                  right: QuizmoSpace.md,
                                ),
                                child: ExcludeSemantics(
                                  child: AvatarCircle(
                                    key: ValueKey('admission-avatar-$id'),
                                    size: 56,
                                    name: state.requests[id]!.name,
                                    picture: Image.memory(
                                      avatar,
                                      fit: BoxFit.cover,
                                    ),
                                  ),
                                ),
                              ),
                            Expanded(
                              child: Text(
                                state.requests[id]!.name,
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                            ),
                          ],
                        ),
                        Text(
                          admissionTeamLabel(context, state.requests[id]!),
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                        ),
                        const SizedBox(height: QuizmoSpace.sm),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                key: ValueKey('admission-reject-$id'),
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 48),
                                ),
                                onPressed: () =>
                                    access.decide(id, approve: false),
                                icon: const Icon(Icons.close),
                                label: Text(context.tr('Ablehnen')),
                              ),
                            ),
                            const SizedBox(width: QuizmoSpace.sm),
                            Expanded(
                              child: FilledButton.icon(
                                key: ValueKey('admission-approve-$id'),
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size(0, 48),
                                ),
                                onPressed: state.locked
                                    ? null
                                    : () => access.decide(id, approve: true),
                                icon: const Icon(Icons.check),
                                label: Text(context.tr('Zulassen')),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.tr('Später')),
          ),
          if (waiting.length > 1)
            FilledButton.tonalIcon(
              key: const ValueKey('admission-approve-all'),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: state.locked
                  ? null
                  : () {
                      for (final id in waiting) {
                        access.decide(id, approve: true);
                      }
                    },
              icon: const Icon(Icons.done_all),
              label: Text(context.tr('Alle zulassen')),
            ),
        ],
      );
    },
  );
}
