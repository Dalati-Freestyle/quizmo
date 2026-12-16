import 'dart:convert';

import 'package:flutter/material.dart';

import '../../../core/data/session_checkpoint.dart';
import '../../../core/data/session_recovery.dart';
import '../../common/circus.dart';
import '../../common/quizmo_theme.dart';
import '../../l10n/app_localizations.dart';
import '../host_dashboard_page.dart' deferred as host;
import 'recovery_store.dart';
import '../../common/save_file.dart';

class RecoveryGate extends StatefulWidget {
  const RecoveryGate({required this.child, this.store, super.key});
  final Widget child;
  final SessionRecoveryStore? store;
  static Future<void> reload(BuildContext context) async {
    await context.findAncestorStateOfType<_RecoveryGateState>()?._load();
  }

  @override
  State<RecoveryGate> createState() => _RecoveryGateState();
}

class _RecoveryGateState extends State<RecoveryGate> {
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

  Future<void> _discard() async {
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
    if (confirm != true || !mounted) return;
    setState(() {
      _busy = true;
    });
    try {
      await _store!.acquire();
      try {
        if (!_contents!.matches(await _store!.read())) {
          throw const RecoveryException(
            'The saved game changed. Reload recovery before deleting.',
          );
        }
        await _store!.delete();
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
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_contents == null && _error == null) return widget.child;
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
                                DateTime.fromMicrosecondsSinceEpoch(
                                  checkpoint.savedAtMicros,
                                ).toLocal().toString(),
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
                                if (_contents != null)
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
