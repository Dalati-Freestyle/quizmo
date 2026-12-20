/// Publishing a quiz for self-paced play (#113): the quiz goes to a Quizmo
/// server with a deadline; everybody with the link plays alone until then.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/models/models.dart';
import '../../core/net/self_paced_client.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import 'self_paced_results_view.dart';
import 'self_paced_store.dart';

Future<void> showSelfPacedPublishDialog(BuildContext context, Quiz quiz) =>
    showDialog<void>(
      context: context,
      builder: (_) => SelfPacedPublishDialog(quiz: quiz),
    );

class SelfPacedPublishDialog extends StatefulWidget {
  const SelfPacedPublishDialog({required this.quiz, this.store, super.key});

  final Quiz quiz;
  final SelfPacedStore? store;

  @override
  State<SelfPacedPublishDialog> createState() => _SelfPacedPublishDialogState();
}

class _SelfPacedPublishDialogState extends State<SelfPacedPublishDialog> {
  late final SelfPacedStore _store = widget.store ?? SelfPacedStore();
  final _server = TextEditingController(text: kIsWeb ? Uri.base.origin : '');
  DateTime _deadline = DateTime.now().add(const Duration(days: 7));
  bool _busy = false;
  double? _progress;
  String? _error;
  Uri? _link;
  List<OwnedSelfPacedRun> _owned = const [];

  int get _playable =>
      widget.quiz.questions.where((q) => q.resolvesItself).length;

  @override
  void initState() {
    super.initState();
    unawaited(_restore());
  }

  Future<void> _restore() async {
    final server = await _store.lastServer();
    final owned = await _store.ownedRuns();
    if (!mounted) return;
    setState(() {
      if (!kIsWeb && server != null) _server.text = server;
      _owned = owned;
    });
  }

  @override
  void dispose() {
    _server.dispose();
    super.dispose();
  }

  Uri? get _origin {
    final text = _server.text.trim();
    final uri = Uri.tryParse(text.contains('://') ? text : 'https://$text');
    return uri == null || uri.host.isEmpty ? null : uri;
  }

  Future<void> _pickDeadline() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _deadline,
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_deadline),
    );
    if (time == null || !mounted) return;
    setState(
      () => _deadline = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      ),
    );
  }

  Future<void> _publish() async {
    final origin = _origin;
    if (origin == null || _busy) return;
    if (!_deadline.isAfter(DateTime.now())) {
      setState(
        () => _error = context.tr('Das Ende muss in der Zukunft liegen.'),
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _progress = 0;
    });
    final client = SelfPacedClient(origin: origin);
    try {
      final run = await client.publish(
        widget.quiz,
        _deadline,
        onProgress: (value) {
          if (mounted) setState(() => _progress = value);
        },
      );
      final owned = OwnedSelfPacedRun(
        id: run.id,
        title: widget.quiz.name,
        origin: origin,
        ownerKey: run.ownerKey,
        deadline: _deadline.toUtc(),
        link: run.link,
      );
      await _store.addOwnedRun(owned);
      await _store.saveServer(_server.text.trim());
      if (!mounted) return;
      setState(() {
        _link = run.link;
        _owned = [owned, ..._owned];
      });
    } on Object catch (error) {
      if (mounted) {
        setState(
          () => _error = context.tr('Veröffentlichen fehlgeschlagen: {0}', [
            '$error',
          ]),
        );
      }
    } finally {
      client.close();
      if (mounted) {
        setState(() {
          _busy = false;
          _progress = null;
        });
      }
    }
  }

  String _date(DateTime value) {
    final local = value.toLocal();
    final m = MaterialLocalizations.of(context);
    return '${m.formatMediumDate(local)} ${m.formatTimeOfDay(TimeOfDay.fromDateTime(local), alwaysUse24HourFormat: true)}';
  }

  @override
  Widget build(BuildContext context) {
    final link = _link;
    final skipped = widget.quiz.questions.length - _playable;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = QuizmoColors.of(context);
    return AlertDialog(
      title: Text(context.tr('Selbstlernmodus')),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                context.tr(
                  'Alle mit dem Link spielen das Quiz allein, wann sie wollen, bis zum Ende. Danach sehen alle Rangliste und Lösungen. Das Quiz liegt dafür auf dem Server; du musst nicht online sein.',
                ),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.45,
                ),
              ),
              if (skipped > 0) ...[
                const SizedBox(height: QuizmoSpace.md),
                Container(
                  padding: const EdgeInsets.all(QuizmoSpace.md),
                  decoration: BoxDecoration(
                    color: colors.warningContainer,
                    borderRadius: BorderRadius.circular(QuizmoRadius.md),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.info_outline,
                        size: 20,
                        color: colors.onWarningContainer,
                      ),
                      const SizedBox(width: QuizmoSpace.sm),
                      Expanded(
                        child: Text(
                          context.tr(
                            '{0} Fragen werden ausgelassen (Buzzer oder Bewertung durch den Spielleiter).',
                            ['$skipped'],
                          ),
                          style: TextStyle(color: colors.onWarningContainer),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: QuizmoSpace.xl),
              if (link == null) ...[
                TextField(
                  controller: _server,
                  enabled: !_busy,
                  decoration: InputDecoration(
                    labelText: context.tr('Quizmo-Server'),
                    hintText: 'https://quiz.example.org',
                    prefixIcon: const Icon(Icons.dns_outlined),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: QuizmoSpace.md),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.event_outlined),
                  title: Text(context.tr('Teilnahme bis')),
                  subtitle: Text(
                    _date(_deadline),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  trailing: TextButton(
                    onPressed: _busy ? null : _pickDeadline,
                    child: Text(context.tr('Ändern')),
                  ),
                ),
                // The bar keeps its place: nothing jumps while uploading.
                SizedBox(
                  height: 6,
                  child: switch (_progress) {
                    final progress? => ClipRRect(
                      borderRadius: BorderRadius.circular(QuizmoRadius.pill),
                      child: LinearProgressIndicator(
                        value: progress,
                        minHeight: 6,
                      ),
                    ),
                    null => null,
                  },
                ),
                if (_error case final error?)
                  Padding(
                    padding: const EdgeInsets.only(top: QuizmoSpace.sm),
                    child: Semantics(
                      liveRegion: true,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.error_outline,
                            size: 20,
                            color: scheme.error,
                          ),
                          const SizedBox(width: QuizmoSpace.sm),
                          Expanded(
                            child: Text(
                              error,
                              style: TextStyle(color: scheme.error),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ] else ...[
                Center(
                  // A QR code stays black on white in every theme.
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(QuizmoRadius.md),
                    ),
                    padding: const EdgeInsets.all(QuizmoSpace.md),
                    child: QrImageView(data: link.toString(), size: 200),
                  ),
                ),
                const SizedBox(height: QuizmoSpace.lg),
                Container(
                  padding: const EdgeInsets.all(QuizmoSpace.md),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(QuizmoRadius.md),
                  ),
                  child: SelectableText(
                    link.toString(),
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(height: QuizmoSpace.sm),
                Center(
                  child: FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 44),
                    ),
                    onPressed: () =>
                        Clipboard.setData(ClipboardData(text: link.toString())),
                    icon: const Icon(Icons.copy),
                    label: Text(context.tr('Kopieren')),
                  ),
                ),
                const SizedBox(height: QuizmoSpace.sm),
              ],
              if (_owned.isNotEmpty)
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text(context.tr('Veröffentlichte Läufe')),
                  children: [
                    for (final run in _owned)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(run.title),
                        subtitle: Text(
                          context.tr('bis {0}', [_date(run.deadline)]),
                        ),
                        trailing: Wrap(
                          children: [
                            IconButton(
                              tooltip: context.tr('Link kopieren'),
                              icon: const Icon(Icons.link),
                              onPressed: () => Clipboard.setData(
                                ClipboardData(text: run.link.toString()),
                              ),
                            ),
                            IconButton(
                              tooltip: context.tr('Ergebnisse'),
                              icon: const Icon(Icons.leaderboard_outlined),
                              onPressed: () => showDialog<void>(
                                context: context,
                                builder: (_) => _RunResultsDialog(run: run),
                              ),
                            ),
                            IconButton(
                              tooltip: context.tr('Aus der Liste entfernen'),
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () async {
                                await _store.removeOwnedRun(run.id);
                                if (!mounted) return;
                                setState(
                                  () => _owned = [
                                    for (final r in _owned)
                                      if (r.id != run.id) r,
                                  ],
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.tr('Schließen')),
        ),
        if (link == null)
          FilledButton(
            onPressed: _busy || _origin == null || _playable == 0
                ? null
                : _publish,
            child: Text(context.tr('Veröffentlichen')),
          ),
      ],
    );
  }
}

class _RunResultsDialog extends StatelessWidget {
  const _RunResultsDialog({required this.run});

  final OwnedSelfPacedRun run;

  Future<SelfPacedResults> _load() async {
    final client = SelfPacedClient(origin: run.origin);
    try {
      return await client.results(run.id, ownerKey: run.ownerKey);
    } finally {
      client.close();
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(run.title),
    content: SizedBox(
      width: 640,
      child: FutureBuilder<SelfPacedResults>(
        future: _load(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.cloud_off_outlined,
                  color: Theme.of(context).colorScheme.error,
                ),
                const SizedBox(width: QuizmoSpace.md),
                Expanded(
                  child: Text(
                    context.tr('Ergebnisse nicht abrufbar: {0}', [
                      '${snapshot.error}',
                    ]),
                  ),
                ),
              ],
            );
          }
          final results = snapshot.data;
          if (results == null) {
            return const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          if (results.isProgress) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.hourglass_top,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: QuizmoSpace.md),
                Expanded(
                  child: Text(
                    context.tr(
                      'Läuft noch: {0} Teilnehmende, {1} fertig. Die Ergebnisse gibt es nach dem Ende.',
                      ['${results.participants}', '${results.finished}'],
                    ),
                  ),
                ),
              ],
            );
          }
          // Only the full results need the tall, scrolling box.
          return SizedBox(
            height: 520,
            child: SelfPacedResultsView(results: results),
          );
        },
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.tr('Schließen')),
      ),
    ],
  );
}
