import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../../core/data/session_checkpoint.dart';
import '../../../core/data/session_recovery.dart';
import '../../common/circus.dart';
import '../../common/quizmo_theme.dart';
import '../../common/saved_at.dart';
import '../../diagnostics/host_log_store.dart';
import '../../l10n/app_localizations.dart';
import '../host_dashboard_page.dart' deferred as host;
import 'recovery_store.dart';
import '../../common/save_file.dart';

class RecoveryGate extends StatefulWidget {
  const RecoveryGate({required this.child, this.store, super.key});
  final Widget child;
  final SessionRecoveryStore? store;

  /// Looks for a saved game again after a game was left. The main menu stays
  /// on screen and offers it ([SavedGame]).
  static Future<void> reload(BuildContext context) async {
    final gate = context.findAncestorStateOfType<_RecoveryGateState>();
    if (gate == null) return;
    gate._menu = true;
    await gate._load();
  }

  @override
  State<RecoveryGate> createState() => _RecoveryGateState();
}

/// The saved game for the pages below the [RecoveryGate], `null` without one.
class SavedGame extends InheritedWidget {
  const SavedGame._({
    required this.name,
    required this.open,
    required this.discard,
    required super.child,
  });

  /// Name of its quiz; `null` when it cannot be read.
  final String? name;

  /// Shows the page that resumes, exports or discards it.
  final VoidCallback open;

  /// Asks, then deletes it; whether it is gone.
  final Future<bool> Function() discard;

  static SavedGame? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SavedGame>();

  @override
  bool updateShouldNotify(SavedGame oldWidget) => name != oldWidget.name;
}

class _RecoveryGateState extends State<RecoveryGate> {
  /// The main menu was chosen; the saved game waits there.
  bool _menu = false;
  SessionRecoveryStore? _store;
  SessionCheckpoint? _checkpoint;
  RecoveryRecord? _contents;
  String? _error;
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _checkpoint = null;
    _contents = null;
    try {
      _store ??= widget.store ?? await createRecoveryStore();
      _contents = await _store!.read();
      _checkpoint = _contents?.decode();
      _error = null;
      if (_contents == null) _menu = false;
    } on Object catch (error) {
      _error = '$error';
    }
    if (mounted) {
      setState(() {
        _loading = false;
      });
    }
  }

  Future<void> _resume() async {
    setState(() {
      _busy = true;
    });
    try {
      await host.loadLibrary();
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => host.HostDashboardPage(
            quiz: _checkpoint!.quiz,
            checkpoint: _checkpoint,
            recoveryStore: _store,
          ),
        ),
      );
      if (!mounted) return;
      // Leaving the game leads to the main menu, not back to this page.
      _menu = true;
      await _load();
    } on Object {
      if (mounted) {
        setState(() {
          _error =
              'Recovery view could not be opened. Reload Quizmo and retry.';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<void> _export() async {
    setState(() {
      _busy = true;
    });
    try {
      final saved = await saveFile(
        'session.quizmo-report.json',
        utf8.encode(_checkpoint!.exportReport()),
        mimeType: 'application/json',
        dialogTitle: context.tr('Export private session report'),
      );
      if (saved && mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(context.tr('Report exported.'))),
        );
      }
    } on Object {
      if (mounted) {
        setState(() {
          _error = 'Report export failed. Check storage permissions and retry.';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<void> _discard() async => _discardSaved();

  Future<bool> _discardSaved() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.tr('Delete saved game?')),
        content: Text(
          context.tr(
            'This permanently deletes the saved game and participant resume credentials.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.tr('Cancel')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 44),
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.tr('Discard')),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return false;
    setState(() {
      _busy = true;
    });
    try {
      await _store!.acquire();
      try {
        // Something that cannot be read cannot be compared either.
        if (_contents != null && !_contents!.matches(await _store!.read())) {
          throw const RecoveryException(
            'The saved game changed. Reload recovery before deleting.',
          );
        }
        await _store!.delete();
        unawaited(HostLogStore.instance.deleteDevices());
      } finally {
        await _store!.release();
      }
      await _load();
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          _error = '$error';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
    return _contents == null && _error == null;
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_contents == null && _error == null) return widget.child;
    if (_menu) {
      return SavedGame._(
        name: _checkpoint?.quiz.name,
        open: () => setState(() => _menu = false),
        discard: _discardSaved,
        child: widget.child,
      );
    }
    final checkpoint = _checkpoint;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    Widget note(String text) => Padding(
      padding: const EdgeInsets.only(top: QuizmoSpace.sm),
      child: Text(
        text,
        style: theme.textTheme.bodySmall?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
      ),
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('Saved game recovery')),
        backgroundColor: Colors.transparent,
      ),
      extendBodyBehindAppBar: true,
      body: QuizmoBackdrop(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(QuizmoSpace.lg),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: Card(
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Entry screen: the awning of the big top, once.
                      const AwningBand(height: 14),
                      Padding(
                        padding: const EdgeInsets.all(QuizmoSpace.lg),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (checkpoint != null) ...[
                              Text(
                                checkpoint.quiz.name,
                                style: theme.textTheme.headlineSmall,
                              ),
                              const SizedBox(height: QuizmoSpace.xs),
                              Text(
                                savedAtText(context, checkpoint.savedAtMicros),
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                              const SizedBox(height: QuizmoSpace.sm),
                              note(
                                context.tr(
                                  'Recovery starts paused. Choose saved time, a fresh timer or a soft timer on the host dashboard. Accepted answers and points are retained.',
                                ),
                              ),
                              note(
                                context.tr(
                                  'Internet recovery creates a new room. Old internet links are invalid; share the new invitation and TV links. LAN addresses may also change.',
                                ),
                              ),
                              note(
                                context.tr(
                                  'Resume uses this device and browser profile. The private report contains answers, solutions and media, but no resume credentials and cannot restore player access. Do not share it publicly.',
                                ),
                              ),
                              const SizedBox(height: QuizmoSpace.lg),
                              FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size.fromHeight(52),
                                ),
                                onPressed: _busy ? null : _resume,
                                icon: const Icon(Icons.play_arrow),
                                label: Text(context.tr('Continue saved game')),
                              ),
                            ],
                            if (_error != null) ...[
                              const SizedBox(height: QuizmoSpace.md),
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  color: scheme.errorContainer,
                                  borderRadius: BorderRadius.circular(
                                    QuizmoRadius.md,
                                  ),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.all(QuizmoSpace.md),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Icon(
                                        Icons.error_outline,
                                        color: scheme.onErrorContainer,
                                      ),
                                      const SizedBox(width: QuizmoSpace.sm),
                                      Expanded(
                                        child: Text(
                                          context.tr(_error!),
                                          style: TextStyle(
                                            color: scheme.onErrorContainer,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                            const SizedBox(height: QuizmoSpace.sm),
                            // Retry and the destructive way out: quiet, apart from
                            // the main action.
                            Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              spacing: QuizmoSpace.sm,
                              children: [
                                if (checkpoint != null)
                                  TextButton.icon(
                                    onPressed: _busy ? null : _export,
                                    icon: const Icon(Icons.download_outlined),
                                    label: Text(
                                      context.tr(
                                        'Export private session report',
                                      ),
                                    ),
                                  ),
                                TextButton.icon(
                                  onPressed: _busy ? null : _load,
                                  icon: const Icon(Icons.refresh),
                                  label: Text(context.tr('Retry')),
                                ),
                                TextButton.icon(
                                  key: const ValueKey('recovery-menu'),
                                  onPressed: _busy
                                      ? null
                                      : () => setState(() => _menu = true),
                                  icon: const Icon(Icons.home_outlined),
                                  label: Text(context.tr('Hauptmenü')),
                                ),
                                if (_store != null)
                                  TextButton.icon(
                                    style: TextButton.styleFrom(
                                      foregroundColor: scheme.error,
                                    ),
                                    onPressed: _busy ? null : _discard,
                                    icon: const Icon(Icons.delete_outline),
                                    label: Text(context.tr('Discard')),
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
            ),
          ),
        ),
      ),
    );
  }
}
