/// Taking the library of another device (#222, #223) or of a file (#224) over:
/// what would happen, overwrite or merge, the differences side by side, and
/// the progress. The library changes only at the very end.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/library/library_document.dart';
import '../../core/library/library_media.dart';
import '../../core/library/library_sync.dart';
import '../../core/models/models.dart';
import '../common/progress_dialog.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import '../memes/meme_library_ui.dart' show MemeBoxPreview;
import 'library_sync_service.dart';

/// `3,4 GB`, `12 MB`, `1,4 MB`, `40 KB`.
String librarySize(BuildContext context, int bytes) {
  const mb = 1024 * 1024;
  return context.decimals(
    bytes >= 1024 * mb
        ? '${(bytes / (1024 * mb)).toStringAsFixed(1)} GB'
        : bytes >= 10 * mb
        ? '${bytes ~/ mb} MB'
        : bytes >= mb
        ? '${(bytes / mb).toStringAsFixed(1)} MB'
        : '${(bytes / 1024).ceil()} KB',
  );
}

/// Shows what [document] would change and takes it over when the person says
/// so; pops with `true` then.
class LibrarySyncPage extends StatefulWidget {
  /// Opens the page; [read] brings the media this device lacks.
  const LibrarySyncPage({
    required this.document,
    required this.service,
    required this.read,
    super.key,
  });

  final LibraryDocument document;
  final LibrarySyncService service;
  final LibraryMediaReader read;

  @override
  State<LibrarySyncPage> createState() => _LibrarySyncPageState();
}

enum _DecideBy { receiver, sender, each }

class _LibrarySyncPageState extends State<LibrarySyncPage> {
  LibrarySyncPlan? _plan;
  int _bytes = 0;
  String? _error;
  var _mode = LibrarySyncMode.overwrite;

  /// Whether the differences are on screen, and how they are decided.
  bool _deciding = false;
  _DecideBy? _by;
  final _choices = <String, SyncSide>{};
  bool _busy = false;
  bool _cancelled = false;

  String get _there => widget.document.device.name;
  String get _here =>
      context.tr('{0} (dieses Gerät)', [widget.service.self.name]);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _cancelled = true;
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final plan = await widget.service.plan(widget.document);
      final missing = await widget.service.missing(widget.document);
      if (!mounted) return;
      setState(() {
        _plan = plan;
        _bytes = missing.fold(0, (sum, medium) => sum + medium.bytes);
        // Answers to what is no longer different are gone.
        final keys = {for (final d in plan.differences) d.key};
        _choices.removeWhere((key, _) => !keys.contains(key));
      });
    } on Object catch (error) {
      if (mounted) setState(() => _error = '$error');
    }
  }

  void _decideBy(_DecideBy by) => setState(() {
    _by = by;
    _choices.clear();
    if (by == _DecideBy.each) return;
    for (final difference in _plan!.differences) {
      _choices[difference.key] = by == _DecideBy.sender
          ? SyncSide.sender
          : SyncSide.receiver;
    }
  });

  void _next() {
    final plan = _plan!;
    if (_mode == LibrarySyncMode.merge &&
        plan.differences.isNotEmpty &&
        !_deciding) {
      setState(() => _deciding = true);
      return;
    }
    unawaited(_take());
  }

  Future<void> _take() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await runWithProgress(
        context,
        title: context.tr('Bibliothek wird übernommen'),
        work: (step) => widget.service.take(
          widget.document,
          read: widget.read,
          mode: _mode,
          choices: _choices,
          cancelled: () => _cancelled,
        ),
      );
      if (mounted) Navigator.of(context).pop(true);
    } on LibraryChangedException catch (error) {
      await _load();
      if (mounted) {
        setState(() {
          _busy = false;
          _by = _DecideBy.each;
          _error = '$error';
        });
      }
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '$error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    return PopScope(
      canPop: !_deciding && !_busy,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && !_busy) setState(() => _deciding = false);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            _deciding
                ? context.tr('Unterschiede')
                : context.tr('Bibliothek übernehmen'),
          ),
        ),
        bottomNavigationBar: plan == null
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(QuizmoSpace.lg),
                  child: Align(
                    heightFactor: 1,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: _width),
                      child: _actions(plan),
                    ),
                  ),
                ),
              ),
        body: plan == null
            ? Center(
                child: _error == null
                    ? const CircularProgressIndicator()
                    : Padding(
                        padding: const EdgeInsets.all(QuizmoSpace.xl),
                        child: _problem(),
                      ),
              )
            : LayoutBuilder(
                builder: (context, constraints) {
                  final side = ((constraints.maxWidth - _width) / 2).clamp(
                    QuizmoSpace.lg,
                    double.infinity,
                  );
                  final padding = EdgeInsets.symmetric(
                    horizontal: side,
                    vertical: QuizmoSpace.lg,
                  );
                  return _deciding
                      ? _differences(plan, padding)
                      : ListView(padding: padding, children: _overview(plan));
                },
              ),
      ),
    );
  }

  static const double _width = 720;

  Widget _problem() => Semantics(
    liveRegion: true,
    child: Row(
      key: const ValueKey('library-sync-error'),
      children: [
        Icon(Icons.error_outline, color: Theme.of(context).colorScheme.error),
        const SizedBox(width: QuizmoSpace.md),
        Expanded(child: Text(context.tr(_error!))),
      ],
    ),
  );

  Widget _actions(LibrarySyncPlan plan) {
    final open = _mode == LibrarySyncMode.merge
        ? plan.open(_choices).length
        : 0;
    final undecided = _deciding && open > 0;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (undecided && _by == _DecideBy.each)
          Padding(
            padding: const EdgeInsets.only(bottom: QuizmoSpace.sm),
            child: Text(
              context.tr('Noch {0} offen', [open]),
              key: const ValueKey('library-sync-open'),
              textAlign: TextAlign.center,
            ),
          ),
        FilledButton(
          key: const ValueKey('library-sync-take'),
          onPressed: _busy || undecided ? null : _next,
          child: Text(
            _mode == LibrarySyncMode.merge &&
                    plan.differences.isNotEmpty &&
                    !_deciding
                ? context.tr('Weiter zu den Unterschieden')
                : context.tr('Jetzt übernehmen'),
          ),
        ),
      ],
    );
  }

  List<Widget> _overview(LibrarySyncPlan plan) {
    final theme = Theme.of(context);
    final quiet = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    Widget line(IconData icon, String name, SyncCounts counts) => ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon),
      title: Text(context.tr(name)),
      subtitle: Text(
        counts.added + counts.same + counts.different == 0
            ? context.tr('Nichts dabei')
            : [
                if (counts.added > 0) context.tr('{0} neu', [counts.added]),
                if (counts.different > 0)
                  context.tr('{0} unterschiedlich', [counts.different]),
                if (counts.same > 0)
                  context.tr('{0} schon vorhanden', [counts.same]),
              ].join(' · '),
      ),
    );
    return [
      if (_error != null) ...[
        _problem(),
        const SizedBox(height: QuizmoSpace.lg),
      ],
      Text(
        context.tr('Bibliothek von „{0}“', [_there]),
        style: theme.textTheme.titleLarge,
      ),
      const SizedBox(height: QuizmoSpace.sm),
      line(Icons.quiz_outlined, 'Quizze', plan.quizzes),
      line(Icons.mood, 'Meme-Sets', plan.sets),
      line(Icons.image_outlined, 'Meme-Vorlagen', plan.templates),
      line(Icons.help_outline, 'Fragen im Fragenpool', plan.questions),
      Text(
        _bytes == 0
            ? context.tr('Alle Bilder, Töne und Videos sind schon hier.')
            : context.tr('Zu übertragen: {0}', [librarySize(context, _bytes)]),
        key: const ValueKey('library-sync-size'),
        style: theme.textTheme.titleSmall,
      ),
      const SizedBox(height: QuizmoSpace.sm),
      Text(
        context.tr(
          'Was es nur auf diesem Gerät gibt, bleibt erhalten. Statistik und Zähler werden nie doppelt gezählt.',
        ),
        style: quiet,
      ),
      const SizedBox(height: QuizmoSpace.xl),
      Text(
        context.tr('Was ist mit Dingen, die es auf beiden Geräten gibt?'),
        style: theme.textTheme.titleMedium,
      ),
      RadioGroup<LibrarySyncMode>(
        groupValue: _mode,
        onChanged: (value) => setState(() => _mode = value!),
        child: Column(
          children: [
            RadioListTile(
              key: const ValueKey('library-sync-overwrite'),
              contentPadding: EdgeInsets.zero,
              value: LibrarySyncMode.overwrite,
              title: Text(context.tr('Überschreiben')),
              subtitle: Text(
                context.tr(
                  'Bei Unterschieden gilt der Stand von „{0}“. Ersetzte Quizze bleiben im Versionsverlauf.',
                  [_there],
                ),
              ),
            ),
            RadioListTile(
              key: const ValueKey('library-sync-merge'),
              contentPadding: EdgeInsets.zero,
              value: LibrarySyncMode.merge,
              title: Text(context.tr('Zusammenführen')),
              subtitle: Text(
                plan.differences.isEmpty
                    ? context.tr('Es gibt keine Unterschiede zu entscheiden.')
                    : context.tr(
                        'Quizmo fragt dich bei {0} Unterschieden. Zähler beider Geräte zählen zusammen.',
                        [plan.differences.length],
                      ),
              ),
            ),
          ],
        ),
      ),
      if (_mode == LibrarySyncMode.overwrite && plan.replacesCleanup)
        Padding(
          padding: const EdgeInsets.only(top: QuizmoSpace.md),
          child: Row(
            key: const ValueKey('library-sync-cleanup'),
            children: [
              Icon(
                Icons.warning_amber,
                color: QuizmoColors.of(context).warning,
              ),
              const SizedBox(width: QuizmoSpace.md),
              Expanded(
                child: Text(
                  context.tr(
                    'Auf diesem Gerät ist ein Aufräumen angefangen. Es wird durch das von „{0}“ ersetzt.',
                    [_there],
                  ),
                ),
              ),
            ],
          ),
        ),
    ];
  }

  Widget _differences(LibrarySyncPlan plan, EdgeInsets padding) {
    final theme = Theme.of(context);
    final head = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_error != null) ...[
          _problem(),
          const SizedBox(height: QuizmoSpace.lg),
        ],
        Text(
          context.tr('{0} Unterschiede. Was soll gelten?', [
            plan.differences.length,
          ]),
          style: theme.textTheme.titleLarge,
        ),
        const SizedBox(height: QuizmoSpace.sm),
        RadioGroup<_DecideBy>(
          groupValue: _by,
          onChanged: (value) => _decideBy(value!),
          child: Column(
            children: [
              for (final (value, title) in [
                (_DecideBy.receiver, context.tr('Nur {0}', [_here])),
                (_DecideBy.sender, context.tr('Nur {0}', [_there])),
                (_DecideBy.each, context.tr('Unterschiede einzeln bewerten')),
              ])
                RadioListTile(
                  key: ValueKey('library-sync-by-${value.name}'),
                  contentPadding: EdgeInsets.zero,
                  value: value,
                  title: Text(title),
                ),
            ],
          ),
        ),
        const SizedBox(height: QuizmoSpace.lg),
      ],
    );
    final each = _by == _DecideBy.each;
    // Built as they are scrolled to: there may be hundreds with pictures.
    return ListView.builder(
      padding: padding,
      itemCount: 1 + (each ? plan.differences.length : 0),
      itemBuilder: (context, index) {
        if (index == 0) return head;
        final difference = plan.differences[index - 1];
        return _DifferenceCard(
          key: ValueKey('library-sync-${difference.key}'),
          difference: difference,
          here: _here,
          there: _there,
          choice: _choices[difference.key],
          onChoice: (side) => setState(() => _choices[difference.key] = side),
        );
      },
    );
  }
}

/// One difference: both versions next to each other, one to choose.
class _DifferenceCard extends StatelessWidget {
  const _DifferenceCard({
    required this.difference,
    required this.here,
    required this.there,
    required this.choice,
    required this.onChoice,
    super.key,
  });

  final SyncDifference difference;
  final String here;
  final String there;
  final SyncSide? choice;
  final ValueChanged<SyncSide> onChoice;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (icon, kind, title) = switch (difference) {
      QuizDifference(:final local) => (Icons.quiz_outlined, 'Quiz', local.name),
      MemeSetDifference(:final local) => (
        Icons.folder_outlined,
        'Name des Meme-Sets',
        local.name,
      ),
      TemplateDifference(:final local) => (
        Icons.image_outlined,
        'Meme-Vorlage',
        local.name,
      ),
      PoolDifference(:final local) => (
        Icons.help_outline,
        'Frage im Fragenpool',
        markdownToPlain(local.question.prompt),
      ),
      CleanupDifference(:final template) => (
        Icons.cleaning_services_outlined,
        'Angefangenes Aufräumen',
        template.name,
      ),
    };
    return Card(
      margin: const EdgeInsets.only(bottom: QuizmoSpace.md),
      child: Padding(
        padding: const EdgeInsets.all(QuizmoSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, size: 20),
                const SizedBox(width: QuizmoSpace.sm),
                Text(context.tr(kind), style: theme.textTheme.labelLarge),
              ],
            ),
            if (title.isNotEmpty)
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium,
              ),
            const SizedBox(height: QuizmoSpace.sm),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: _version(context, SyncSide.receiver)),
                  const SizedBox(width: QuizmoSpace.sm),
                  Expanded(child: _version(context, SyncSide.sender)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _version(BuildContext context, SyncSide side) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final selected = choice == side;
    final name = side == SyncSide.receiver ? here : there;
    final (texts, image) = _content(context, side);
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected
            ? scheme.surfaceContainerHighest
            : scheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(QuizmoRadius.md),
          side: BorderSide(
            width: 2,
            color: selected ? scheme.primary : scheme.outlineVariant,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('library-sync-${difference.key}-${side.name}'),
          onTap: () => onChoice(side),
          child: Padding(
            padding: const EdgeInsets.all(QuizmoSpace.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Icon and frame say which one is chosen, not only colour.
                Row(
                  children: [
                    Icon(
                      selected
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                      size: 18,
                      color: selected
                          ? scheme.primary
                          : scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: QuizmoSpace.xs),
                    Expanded(
                      child: Text(name, style: theme.textTheme.labelLarge),
                    ),
                  ],
                ),
                const SizedBox(height: QuizmoSpace.sm),
                if (image != null) ...[
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 220),
                    child: Center(
                      heightFactor: 1,
                      child: MemeBoxPreview(image: image),
                    ),
                  ),
                  const SizedBox(height: QuizmoSpace.xs),
                ],
                for (final text in texts)
                  Text(text, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ),
      ),
    );
  }

  (List<String>, MemeImage?) _content(BuildContext context, SyncSide side) {
    final mine = side == SyncSide.receiver;
    String date(DateTime at) =>
        MaterialLocalizations.of(context).formatShortDate(at.toLocal());
    switch (difference) {
      case QuizDifference(:final local, :final incoming):
        final quiz = mine ? local : incoming;
        return (
          [
            quiz.name,
            context.tr('{0} Fragen', [quiz.questions.length]),
            context.tr('Geändert am {0}', [date(quiz.updatedAt)]),
          ],
          null,
        );
      case MemeSetDifference(:final local, :final incoming):
        return ([(mine ? local : incoming).name], null);
      case TemplateDifference(:final local, :final incoming):
        final shown = mine ? local : incoming;
        return (
          [
            if (shown.name.isNotEmpty) shown.name,
            context.tr('{0} Textfelder', [shown.boxes.length]),
            if (shown.crop != null) context.tr('Zugeschnitten'),
          ],
          // The same picture: the bytes are here.
          local.withLayout(shown.boxes, shown.crop),
        );
      case PoolDifference(:final local, :final incoming):
        final entry = mine ? local : incoming;
        return (
          [
            markdownToPlain(entry.question.prompt),
            if (entry.question.hasSolution) entry.question.solutionLabel,
            if (entry.difficulty case final difficulty?)
              context.tr(difficulty.labelKey),
          ],
          null,
        );
      case CleanupDifference(:final template, :final local, :final incoming):
        final decision = mine ? local : incoming;
        return (
          [
            context.tr(switch (decision.choice) {
              'keep' => 'Behalten',
              'remove' => 'Löschen',
              _ => 'Noch nicht entschieden',
            }),
            if (decision.edit != null) context.tr('Textfelder geändert'),
          ],
          template.asset.hasData ? decision.on(template) : null,
        );
    }
  }
}
