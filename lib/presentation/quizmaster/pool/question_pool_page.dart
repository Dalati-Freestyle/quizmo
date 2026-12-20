/// The question pool (#4): manage questions independently of quizzes, search
/// and filter them, and take copies into a quiz.
library;

import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../../core/data/background.dart';
import '../../../core/data/question_pool_repository.dart';
import '../../../core/models/models.dart';
import '../../../core/sync/clock.dart';
import '../../common/progress_dialog.dart';
import '../../common/quizmo_theme.dart';
import '../../l10n/app_localizations.dart';
import '../editor/question_editor.dart';
import '../editor/quiz_file_transfer.dart';
import '../editor/quiz_library_repository.dart';
import '../../../core/data/quiz_repository.dart';
import '../editor/category_field.dart';
import '../table_import/table_export.dart';
import '../table_import/table_import_page.dart';
import 'pool_categories.dart';
import 'question_pool_store.dart';

/// Opens the pool to pick questions for a quiz; returns the chosen entries
/// (empty when cancelled).
Future<List<PoolEntry>> pickFromQuestionPool(
  BuildContext context, {
  QuestionPoolRepository? repository,
}) async =>
    await Navigator.of(context).push<List<PoolEntry>>(
      MaterialPageRoute(
        builder: (_) => QuestionPoolPage(repository: repository, picking: true),
      ),
    ) ??
    const [];

class QuestionPoolPage extends StatefulWidget {
  const QuestionPoolPage({this.repository, this.picking = false, super.key});

  /// The store of the pool; the platform store when `null`.
  final QuestionPoolRepository? repository;

  /// Pick mode: entries are selected and handed back to the quiz editor.
  final bool picking;

  /// The repository used when none is passed (replaced in tests).
  static QuestionPoolRepository Function() defaultRepository =
      createQuestionPoolRepository;

  /// The quiz library random quizzes are saved to (replaced in tests).
  static QuizRepository Function() quizRepository = createQuizRepository;

  @override
  State<QuestionPoolPage> createState() => _QuestionPoolPageState();
}

class _QuestionPoolPageState extends State<QuestionPoolPage> {
  late final QuestionPoolRepository _repository =
      widget.repository ?? QuestionPoolPage.defaultRepository();
  QuestionPool _pool = const QuestionPool();
  PoolFilter _filter = const PoolFilter();
  final Set<String> _selected = {};
  bool _loading = true;
  String? _error;
  bool _onlyUnused = false;

  /// Hands the chosen entries to the quiz editor and counts their use.
  Future<void> _take() async {
    final chosen = [
      for (final entry in _pool.entries)
        if (_selected.contains(entry.id)) entry,
    ];
    await _change(_pool.markUsed(_selected));
    if (mounted) Navigator.pop(context, chosen);
  }

  /// Completes tags, difficulty and category of the selected entries.
  Future<void> _completeSelection() async {
    final meta = await showDialog<_PoolMeta>(
      context: context,
      builder: (_) => _MetaDialog(
        title: context.tr('{0} Fragen ergänzen', [_selected.length]),
        knownTags: _pool.tags,
        categories: _pool.categories,
        bulk: true,
      ),
    );
    if (meta == null || !mounted) return;
    await _change(
      _pool.completeMetadata(
        {..._selected},
        addTags: meta.tags,
        difficulty: meta.difficulty,
        category: (meta.category?.isEmpty ?? true) ? null : meta.category,
      ),
    );
    if (mounted) setState(_selected.clear);
  }

  /// Draws a random quiz from the pool and saves it in the library (#4).
  Future<void> _randomQuiz() async {
    final tr = context.tr;
    final messenger = ScaffoldMessenger.of(context);
    final plan = await showDialog<(String, RandomQuizPlan)>(
      context: context,
      builder: (_) => _RandomQuizDialog(
        tags: _pool.tags,
        filter: _filter,
        onlyUnused: _onlyUnused,
        available: _pool.search(_filter).length,
      ),
    );
    if (plan == null || !mounted) return;
    final (name, request) = plan;
    final selection = _pool.draw(request, Random());
    if (selection.shortfalls.isNotEmpty) {
      final proceed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(tr('Der Pool reicht nicht ganz')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final shortfall in selection.shortfalls)
                Text(
                  shortfall.tag == null
                      ? tr('Insgesamt: {0} gewünscht, {1} passende Fragen.', [
                          shortfall.wanted,
                          shortfall.available,
                        ])
                      : tr('„{0}“: {1} gewünscht, {2} passende Fragen.', [
                          shortfall.tag,
                          shortfall.wanted,
                          shortfall.available,
                        ]),
                ),
              const SizedBox(height: QuizmoSpace.sm),
              Text(tr('Fragen werden nicht wiederholt.')),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(tr('Abbrechen')),
            ),
            FilledButton(
              key: const ValueKey('random-anyway'),
              onPressed: selection.entries.isEmpty
                  ? null
                  : () => Navigator.pop(dialogContext, true),
              child: Text(
                tr('Mit {0} Fragen erstellen', [selection.entries.length]),
              ),
            ),
          ],
        ),
      );
      if (proceed != true || !mounted) return;
    }
    final now = DateTime.now().toUtc();
    final quiz = Quiz(
      id: newId('quiz'),
      name: name,
      description: tr('Zufallsquiz aus dem Fragenpool'),
      category: tr('Fragenpool'),
      createdAt: now,
      updatedAt: now,
      questions: QuestionPool.copiesForQuiz(
        selection.entries,
        const {},
        createId: () => newId('question'),
      ),
    );
    try {
      quiz.validate();
      await QuestionPoolPage.quizRepository().save(quiz);
    } on QuizValidationException catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text(error.messages.map(tr).join(' '))),
      );
      return;
    } on QuizRepositoryException catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(tr(error.message))));
      return;
    }
    await _change(_pool.markUsed(selection.entries.map((e) => e.id)));
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          tr('Quiz „{0}“ mit {1} Fragen in der Bibliothek angelegt.', [
            name,
            quiz.questions.length,
          ]),
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      var pool = await _repository.load();
      // Every question of every quiz belongs to the pool (#4).
      try {
        final quizzes = await QuestionPoolPage.quizRepository().loadAll();
        final synced = await _syncInBackground(pool, quizzes);
        if (synced.added + synced.updated > 0) {
          pool = synced.pool;
          await _repository.save(pool);
        }
      } on QuestionPoolException {
        rethrow;
      } on Object {
        // An unreadable library leaves the pool as it is.
      }
      PoolCategories.update(pool.categories);
      if (mounted) setState(() => _pool = pool);
    } on QuestionPoolException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _change(QuestionPool pool) async {
    final previous = _pool;
    setState(() => _pool = pool);
    PoolCategories.update(pool.categories);
    try {
      await _repository.save(pool);
    } on QuestionPoolException catch (error) {
      if (!mounted) return;
      setState(() => _pool = previous);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.tr(error.message))));
    }
  }

  Future<void> _create() async {
    final template = await showDialog<QuestionTemplate>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text(context.tr('Neue Frage')),
        children: [
          for (final template in kQuestionTemplates)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, template),
              child: Row(
                children: [
                  Icon(template.icon),
                  const SizedBox(width: QuizmoSpace.md),
                  Text(context.tr(template.label)),
                ],
              ),
            ),
        ],
      ),
    );
    if (template == null || !mounted) return;
    final question = await _editQuestion(template.create(newId('pool')));
    if (question == null || !mounted) return;
    await _change(
      _pool.addAll(
        [question],
        createId: () => newId('pool'),
        now: DateTime.now().toUtc(),
      ),
    );
  }

  Future<Question?> _editQuestion(Question question) =>
      Navigator.of(context).push<Question>(
        MaterialPageRoute(
          builder: (_) => QuestionEditorPage(
            question: question,
            format: question.hasSolution || question.supportsUniqueness == false
                ? const StandardFormat()
                : const SnowflakeFormat(),
          ),
        ),
      );

  Future<void> _onAction(PoolEntry entry, String action) async {
    switch (action) {
      case 'suggested':
        if (entry.stats.suggestedDifficulty case final suggested?) {
          await _change(
            _pool.replace(entry.copyWith(difficulty: difficultyOf(suggested))),
          );
        }
      case 'edit':
        final edited = await _editQuestion(entry.question);
        if (edited != null && mounted) {
          await _change(
            _pool.replace(
              entry.copyWith(
                question: questionWithId(edited, entry.id),
                editedInPool: true,
              ),
            ),
          );
        }
      case 'meta':
        final meta = await showDialog<_PoolMeta>(
          context: context,
          builder: (_) => _MetaDialog(
            title: context.tr('Tags, Schwierigkeit und Kategorie'),
            knownTags: _pool.tags,
            categories: _pool.categories,
            initial: _PoolMeta(
              entry.tags,
              entry.difficulty,
              entry.question.category ?? '',
            ),
          ),
        );
        if (meta != null && mounted) {
          final category = meta.category ?? '';
          final changedCategory = category != (entry.question.category ?? '');
          await _change(
            _pool.replace(
              entry.copyWith(
                tags: meta.tags,
                difficulty: meta.difficulty,
                question: changedCategory
                    ? Question.fromJson({
                        ...entry.question.toJson(),
                        'category': category.isEmpty ? null : category,
                      })
                    : entry.question,
                editedInPool: changedCategory || entry.editedInPool,
              ),
            ),
          );
        }
      case 'duplicate':
        await _change(
          _pool.duplicate(
            entry.id,
            createId: () => newId('pool'),
            now: DateTime.now().toUtc(),
          ),
        );
      case 'delete':
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(context.tr('Frage aus dem Pool löschen?')),
            content: Text(
              context.tr(
                'Quizze, die die Frage schon enthalten, behalten ihre Kopie.',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: Text(context.tr('Abbrechen')),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.error,
                  foregroundColor: Theme.of(context).colorScheme.onError,
                ),
                onPressed: () => Navigator.pop(dialogContext, true),
                child: Text(context.tr('Löschen')),
              ),
            ],
          ),
        );
        if (confirmed == true && mounted) {
          _selected.remove(entry.id);
          await _change(_pool.remove({entry.id}));
        }
    }
  }

  Future<void> _import() async {
    final messenger = ScaffoldMessenger.of(context);
    final tr = context.tr;
    try {
      final file = await pickQuizFile(
        dialogTitle: tr('Fragenpool importieren'),
      );
      if (file == null || !mounted) return;
      // A bar shows that a large import is still running (#125).
      final imported = await runWithProgress(
        context,
        title: tr('Fragenpool wird importiert'),
        work: (step) async {
          step('Datei wird gelesen');
          final contents = await file.read();
          step('Fragen werden geprüft');
          // Validated completely before anything is stored.
          // A tear-off: a closure would take this page along (#159).
          final imported = await computeInBackground(
            QuestionPool.decode,
            contents,
          );
          await _change(_pool.merge(imported, createId: () => newId('pool')));
          return imported;
        },
      );
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            tr('{0} Fragen importiert.', [imported.entries.length]),
          ),
        ),
      );
    } on QuestionPoolException catch (error) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            error.requiredSchemaVersion != null
                ? tr(
                    'Dieser Fragenpool braucht eine neuere Quizmo-Version. Bitte Quizmo aktualisieren und erneut importieren.',
                  )
                : tr(error.message),
          ),
        ),
      );
    } on Object catch (error) {
      messenger.showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  /// The table menu (#105).
  Future<void> _onTableAction(String action) async {
    final messenger = ScaffoldMessenger.of(context);
    final tr = context.tr;
    try {
      switch (action) {
        case 'import':
          // The assistant stores nothing: leaving it keeps the pool as it is.
          final result = await showTableImport(
            context,
            existing: _pool.entries.map((entry) => entry.question),
          );
          if (result == null || result.rows.isEmpty || !mounted) return;
          final next = _pool.addEntries(
            [
              for (final row in result.rows)
                (
                  question: row.question!,
                  tags: row.tags,
                  difficulty: row.difficulty,
                ),
            ],
            createId: () => newId('pool'),
            now: DateTime.now().toUtc(),
            source: result.fileName.isEmpty ? null : result.fileName,
          );
          await _change(next);
          if (identical(_pool, next)) {
            messenger.showSnackBar(
              SnackBar(
                content: Text(
                  tr('{0} Fragen importiert.', [result.rows.length]),
                ),
              ),
            );
          }
        case 'template-csv':
          await saveQuestionTableTemplate(context, xlsx: false);
        case 'template-xlsx':
          await saveQuestionTableTemplate(context, xlsx: true);
        case 'export':
          await exportQuestionsAsTable(context, [
            for (final entry in _pool.entries)
              (
                question: entry.question,
                tags: entry.tags,
                difficulty: entry.difficulty,
              ),
          ], stem: tableSpeaksGerman(context) ? 'fragenpool' : 'question-pool');
      }
    } on Object catch (error) {
      messenger.showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  Future<void> _export() async {
    final messenger = ScaffoldMessenger.of(context);
    final withStats = _pool.entries.any((entry) => !entry.stats.isEmpty)
        ? await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: Text(context.tr('Fragenpool exportieren')),
              content: Text(
                context.tr(
                  'Die Fragestatistik (Trefferquote, Antwortzeit, häufigste falsche Antworten, keine Namen) mitexportieren?',
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: Text(context.tr('Ohne Statistik')),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(context.tr('Mit Statistik')),
                ),
              ],
            ),
          )
        : false;
    if (withStats == null || !mounted) return;
    try {
      final saved = await exportJsonFile(
        'fragenpool.quizmo-pool.json',
        (withStats ? _pool : _pool.withoutStats()).withJoinedCounts().encode(),
        dialogTitle: context.tr('Fragenpool exportieren'),
      );
      if (saved && mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text(context.tr('Fragenpool exportiert.'))),
        );
      }
    } on Object catch (error) {
      messenger.showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final results = [
      for (final entry in _pool.search(_filter))
        if (!_onlyUnused || entry.timesUsed == 0) entry,
    ];
    final kinds = {
      for (final template in kQuestionTemplates)
        template.create('kind').kindLabel,
    }.toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.picking
              ? context.tr('Fragen aus dem Pool wählen')
              : context.tr('Fragenpool'),
        ),
        actions: [
          if (!widget.picking) ...[
            IconButton(
              key: const ValueKey('pool-random-quiz'),
              tooltip: context.tr('Zufallsquiz erstellen'),
              onPressed: _loading || _pool.entries.isEmpty ? null : _randomQuiz,
              icon: const Icon(Icons.casino_outlined),
            ),
            IconButton(
              tooltip: context.tr('Fragenpool importieren'),
              onPressed: _loading ? null : _import,
              icon: const Icon(Icons.file_open_outlined),
            ),
            IconButton(
              tooltip: context.tr('Fragenpool exportieren'),
              onPressed: _loading || _pool.entries.isEmpty ? null : _export,
              icon: const Icon(Icons.save_alt),
            ),
            // Tables (#105): import, template and export as CSV.
            PopupMenuButton<String>(
              key: const ValueKey('pool-table-menu'),
              tooltip: context.tr('Tabelle (CSV/Excel)'),
              icon: const Icon(Icons.table_view_outlined),
              enabled: !_loading,
              onSelected: _onTableAction,
              itemBuilder: (context) => [
                PopupMenuItem(
                  value: 'import',
                  child: Text(context.tr('Fragen aus Tabelle importieren')),
                ),
                PopupMenuItem(
                  value: 'template-csv',
                  child: Text(context.tr('Vorlage als CSV')),
                ),
                PopupMenuItem(
                  value: 'template-xlsx',
                  child: Text(context.tr('Vorlage als Excel-Datei')),
                ),
                PopupMenuItem(
                  value: 'export',
                  enabled: _pool.entries.isNotEmpty,
                  child: Text(context.tr('Als CSV-Tabelle exportieren')),
                ),
              ],
            ),
          ],
        ],
      ),
      // What can be done with the ticked questions stays attached to the
      // list while it scrolls.
      bottomNavigationBar: widget.picking || _selected.isEmpty
          ? null
          : Material(
              key: const ValueKey('pool-selection-bar'),
              color: scheme.surfaceContainerHigh,
              shape: Border(top: BorderSide(color: scheme.outlineVariant)),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: QuizmoSpace.lg,
                    vertical: QuizmoSpace.sm,
                  ),
                  child: Wrap(
                    spacing: QuizmoSpace.md,
                    runSpacing: QuizmoSpace.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.check_box_outlined,
                            size: 20,
                            color: scheme.primary,
                          ),
                          const SizedBox(width: QuizmoSpace.sm),
                          Text(
                            context.tr('{0} ausgewählt', [_selected.length]),
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                      FilledButton.icon(
                        key: const ValueKey('pool-complete'),
                        // The app theme stretches filled buttons; in this bar
                        // it sits next to the count.
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 44),
                        ),
                        onPressed: _completeSelection,
                        icon: const Icon(Icons.edit_note),
                        label: Text(
                          context.tr('Tags, Schwierigkeit und Kategorie'),
                        ),
                      ),
                      TextButton(
                        onPressed: () => setState(_selected.clear),
                        child: Text(context.tr('Auswahl aufheben')),
                      ),
                    ],
                  ),
                ),
              ),
            ),
      // The selection bar takes the place of "new question" while it shows.
      floatingActionButton: widget.picking
          ? FloatingActionButton.extended(
              key: const ValueKey('pool-take'),
              onPressed: _selected.isEmpty ? null : _take,
              icon: const Icon(Icons.playlist_add),
              label: Text(context.tr('{0} übernehmen', [_selected.length])),
            )
          : _selected.isNotEmpty
          ? null
          : FloatingActionButton.extended(
              key: const ValueKey('pool-new'),
              onPressed: _loading ? null : _create,
              icon: const Icon(Icons.add),
              label: Text(context.tr('Neue Frage')),
            ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? _PoolMessage(
              icon: Icons.error_outline,
              text: context.tr(_error!),
              color: scheme.error,
            )
          : LayoutBuilder(
              builder: (context, constraints) {
                // One readable column, like the quiz library.
                final side = ((constraints.maxWidth - _maxListWidth) / 2).clamp(
                  QuizmoSpace.lg,
                  double.infinity,
                );
                return ListView(
                  padding: EdgeInsets.fromLTRB(side, QuizmoSpace.lg, side, 96),
                  children: [
                    TextField(
                      key: const ValueKey('pool-search'),
                      decoration: InputDecoration(
                        labelText: context.tr('Suchen'),
                        prefixIcon: const Icon(Icons.search),
                      ),
                      onChanged: (text) => setState(
                        () => _filter = _filter.copyWith(text: text),
                      ),
                    ),
                    const SizedBox(height: QuizmoSpace.md),
                    // Filters in groups of one kind each: difficulty, question
                    // kind, what is missing or unused, tags.
                    _FilterGroup(
                      icon: Icons.signal_cellular_alt,
                      label: context.tr("Schwierigkeit"),
                      chips: [
                        for (final difficulty in PoolDifficulty.values)
                          _PoolChip(
                            label: context.tr(difficulty.labelKey),
                            selected: _filter.difficulties.contains(difficulty),
                            onSelected: (on) => setState(
                              () => _filter = _filter.copyWith(
                                difficulties: on
                                    ? {..._filter.difficulties, difficulty}
                                    : ({..._filter.difficulties}
                                        ..remove(difficulty)),
                              ),
                            ),
                          ),
                      ],
                    ),
                    _FilterGroup(
                      icon: Icons.quiz_outlined,
                      label: context.tr("Fragetyp"),
                      chips: [
                        for (final kind in kinds)
                          _PoolChip(
                            label: context.tr(kind),
                            selected: _filter.kinds.contains(kind),
                            onSelected: (on) => setState(
                              () => _filter = _filter.copyWith(
                                kinds: on
                                    ? {..._filter.kinds, kind}
                                    : ({..._filter.kinds}..remove(kind)),
                              ),
                            ),
                          ),
                      ],
                    ),
                    _FilterGroup(
                      icon: Icons.rule,
                      label: context.tr("Lücken"),
                      chips: [
                        // Find what still lacks metadata, to complete it.
                        for (final gap in PoolGap.values)
                          _PoolChip(
                            key: ValueKey('pool-gap-${gap.name}'),
                            avatar: Icons.help_outline,
                            label: context.tr(gap.labelKey),
                            selected: _filter.missing.contains(gap),
                            onSelected: (on) => setState(
                              () => _filter = _filter.copyWith(
                                missing: on
                                    ? {..._filter.missing, gap}
                                    : ({..._filter.missing}..remove(gap)),
                              ),
                            ),
                          ),
                        _PoolChip(
                          key: const ValueKey('pool-only-unused'),
                          avatar: Icons.fiber_new_outlined,
                          label: context.tr('Nur unbenutzte'),
                          selected: _onlyUnused,
                          onSelected: (on) => setState(() => _onlyUnused = on),
                        ),
                      ],
                    ),
                    if (_pool.entries.any(
                      (entry) => entry.stats.isLiked || entry.stats.isDisliked,
                    ))
                      _FilterGroup(
                        icon: Icons.thumbs_up_down_outlined,
                        label: context.tr('Bewertung'),
                        chips: [
                          for (final liked in const [true, false])
                            _PoolChip(
                              key: ValueKey(
                                'pool-${liked ? 'liked' : 'disliked'}',
                              ),
                              avatar: liked
                                  ? Icons.thumb_up_outlined
                                  : Icons.thumb_down_outlined,
                              label: context.tr(
                                liked ? 'Beliebt' : 'Unbeliebt',
                              ),
                              selected: _filter.liked == liked,
                              onSelected: (on) => setState(
                                () => _filter = _filter.copyWith(
                                  liked: on ? liked : null,
                                ),
                              ),
                            ),
                        ],
                      ),
                    if (_pool.tags.isNotEmpty)
                      _FilterGroup(
                        icon: Icons.sell_outlined,
                        label: context.tr("Tags"),
                        chips: [
                          for (final tag in _pool.tags)
                            _PoolChip(
                              key: ValueKey('pool-tag-$tag'),
                              label: tag,
                              selected: _filter.tags.contains(tag),
                              onSelected: (on) => setState(
                                () => _filter = _filter.copyWith(
                                  tags: on
                                      ? {..._filter.tags, tag}
                                      : ({..._filter.tags}..remove(tag)),
                                ),
                              ),
                            ),
                        ],
                      ),
                    const SizedBox(height: QuizmoSpace.sm),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            context.tr('{0} von {1} Fragen', [
                              results.length,
                              _pool.entries.length,
                            ]),
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                        if (results.isNotEmpty)
                          TextButton(
                            key: const ValueKey('pool-select-all'),
                            onPressed: () => setState(
                              () => _selected.addAll(results.map((e) => e.id)),
                            ),
                            child: Text(context.tr('Alle Treffer auswählen')),
                          ),
                      ],
                    ),
                    const SizedBox(height: QuizmoSpace.xs),
                    const Divider(),
                    if (_pool.entries.isEmpty)
                      _PoolMessage(
                        icon: Icons.inventory_2_outlined,
                        text: context.tr(
                          'Der Fragenpool ist leer. Lege eine Frage an oder übernimm Fragen aus einem Quiz.',
                        ),
                      )
                    else if (results.isEmpty)
                      _PoolMessage(
                        key: const ValueKey('pool-no-results'),
                        icon: Icons.search_off,
                        text: context.tr(
                          'Keine Fragen passen zu Suche und Filtern.',
                        ),
                      ),
                    for (final entry in results) ...[
                      _EntryTile(
                        entry: entry,
                        picking: widget.picking,
                        selected: _selected.contains(entry.id),
                        onSelected: (on) => setState(
                          () => on
                              ? _selected.add(entry.id)
                              : _selected.remove(entry.id),
                        ),
                        onAction: (action) => _onAction(entry, action),
                      ),
                      const Divider(),
                    ],
                  ],
                );
              },
            ),
    );
  }

  /// Widest the list gets on a desktop.
  static const double _maxListWidth = 960;
}

/// An empty or failed pool view: an icon and what it means.
class _PoolMessage extends StatelessWidget {
  const _PoolMessage({
    required this.icon,
    required this.text,
    this.color,
    super.key,
  });

  final IconData icon;
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tone = color ?? theme.colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(
        vertical: QuizmoSpace.xxl,
        horizontal: QuizmoSpace.xl,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 40, color: color ?? theme.colorScheme.outline),
          const SizedBox(height: QuizmoSpace.md),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge?.copyWith(color: tone),
            ),
          ),
        ],
      ),
    );
  }
}

/// One group of filter chips, led by an icon that says what they filter.
class _FilterGroup extends StatelessWidget {
  const _FilterGroup({
    required this.icon,
    required this.label,
    required this.chips,
  });

  final IconData icon;

  /// What the chips of this group filter by (tooltip and screen reader).
  final String label;
  final List<Widget> chips;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      // As tall as a chip's touch area, so it lines up with the first row.
      SizedBox(
        height: 48,
        width: 32,
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: Tooltip(
            message: label,
            child: Icon(
              icon,
              size: 18,
              semanticLabel: label,
              color: Theme.of(context).colorScheme.outline,
            ),
          ),
        ),
      ),
      Expanded(
        child: Wrap(spacing: QuizmoSpace.sm, children: chips),
      ),
    ],
  );
}

/// A filter of the pool. Selected: filled, framed in the brand colour and
/// ticked, so the state never rests on colour alone.
class _PoolChip extends StatelessWidget {
  const _PoolChip({
    required this.label,
    required this.selected,
    required this.onSelected,
    this.avatar,
    super.key,
  });

  final String label;
  final bool selected;
  final ValueChanged<bool> onSelected;
  final IconData? avatar;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FilterChip(
      avatar: avatar == null || selected
          ? null
          : Icon(avatar, size: 16, color: scheme.onSurfaceVariant),
      label: Text(label),
      selected: selected,
      onSelected: onSelected,
      selectedColor: scheme.primaryContainer,
      checkmarkColor: scheme.onPrimaryContainer,
      labelStyle: TextStyle(
        color: selected ? scheme.onPrimaryContainer : scheme.onSurface,
        fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
      ),
      side: BorderSide(
        color: selected ? scheme.primary : scheme.outlineVariant,
      ),
    );
  }
}

class _EntryTile extends StatelessWidget {
  const _EntryTile({
    required this.entry,
    required this.picking,
    required this.selected,
    required this.onSelected,
    required this.onAction,
  });

  final PoolEntry entry;
  final bool picking;
  final bool selected;
  final ValueChanged<bool> onSelected;
  final ValueChanged<String> onAction;

  @override
  Widget build(BuildContext context) {
    final question = entry.question;
    final subtitle = [
      context.tr(question.kindLabel),
      if (question.category case final category? when category.isNotEmpty)
        category,
      if (entry.difficulty case final difficulty?)
        context.tr(difficulty.labelKey),
      if (entry.tags.isNotEmpty) entry.tags.join(', '),
      ?entry.source,
      if (entry.timesUsed > 0) context.tr('{0}× verwendet', [entry.timesUsed]),
      ?statsLine(context, entry.stats),
    ].join(' · ');
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final untitled = question.prompt.isEmpty;
    final title = Text(
      untitled
          ? context.tr('Untitled question')
          : markdownToPlain(question.prompt),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.bodyLarge?.copyWith(
        fontWeight: FontWeight.w600,
        color: untitled ? scheme.onSurfaceVariant : scheme.onSurface,
        fontStyle: untitled ? FontStyle.italic : null,
      ),
    );
    final details = Text(
      subtitle,
      style: theme.textTheme.bodySmall?.copyWith(
        color: scheme.onSurfaceVariant,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    final kindIcon = Icon(
      kQuestionTemplates
              .where(
                (template) =>
                    template.create('').runtimeType == question.runtimeType,
              )
              .firstOrNull
              ?.icon ??
          Icons.quiz_outlined,
      size: 20,
      color: scheme.primary,
    );
    // A ticked row is tinted as well; the tick itself carries the state.
    final tint = scheme.primaryContainer.withValues(alpha: 0.35);
    if (picking) {
      return CheckboxListTile(
        key: ValueKey('pool-entry-${entry.id}'),
        contentPadding: const EdgeInsets.symmetric(horizontal: QuizmoSpace.xs),
        controlAffinity: ListTileControlAffinity.leading,
        value: selected,
        selected: selected,
        selectedTileColor: tint,
        onChanged: (on) => onSelected(on ?? false),
        secondary: kindIcon,
        title: title,
        subtitle: details,
      );
    }
    return ListTile(
      key: ValueKey('pool-entry-${entry.id}'),
      contentPadding: const EdgeInsets.symmetric(horizontal: QuizmoSpace.xs),
      selected: selected,
      selectedTileColor: tint,
      horizontalTitleGap: QuizmoSpace.md,
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Checkbox(
            key: ValueKey('pool-select-${entry.id}'),
            value: selected,
            onChanged: (on) => onSelected(on ?? false),
          ),
          const SizedBox(width: QuizmoSpace.xs),
          kindIcon,
        ],
      ),
      title: title,
      subtitle: details,
      onTap: () => onAction('edit'),
      trailing: PopupMenuButton<String>(
        tooltip: context.tr('Frage verwalten'),
        onSelected: onAction,
        itemBuilder: (_) => [
          PopupMenuItem(value: 'edit', child: Text(context.tr('Bearbeiten'))),
          PopupMenuItem(
            value: 'meta',
            child: Text(context.tr('Tags, Schwierigkeit und Kategorie')),
          ),
          if (entry.stats.suggestedDifficulty case final suggested?
              when difficultyOf(suggested) != entry.difficulty)
            PopupMenuItem(
              value: 'suggested',
              child: Text(
                context.tr('Vorgeschlagene Schwierigkeit übernehmen: {0}', [
                  context.tr(difficultyOf(suggested).labelKey),
                ]),
              ),
            ),
          PopupMenuItem(
            value: 'duplicate',
            child: Text(context.tr('Duplizieren')),
          ),
          // Deleting stands apart from the rest.
          const PopupMenuDivider(),
          PopupMenuItem(
            value: 'delete',
            child: Row(
              children: [
                Icon(Icons.delete_outline, size: 20, color: scheme.error),
                const SizedBox(width: QuizmoSpace.sm),
                Text(
                  context.tr('Löschen'),
                  style: TextStyle(color: scheme.error),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

final class _PoolMeta {
  const _PoolMeta(this.tags, this.difficulty, [this.category]);
  final List<String> tags;
  final PoolDifficulty? difficulty;

  /// The category; empty clears it, `null` leaves it (bulk).
  final String? category;
}

class _MetaDialog extends StatefulWidget {
  const _MetaDialog({
    required this.title,
    required this.knownTags,
    this.categories = const [],
    this.initial = const _PoolMeta([], null),
    this.bulk = false,
  });

  final String title;
  final List<String> knownTags;
  final List<String> categories;
  final _PoolMeta initial;

  /// Several entries: tags are added, empty fields leave the entries as
  /// they are.
  final bool bulk;

  @override
  State<_MetaDialog> createState() => _MetaDialogState();
}

class _MetaDialogState extends State<_MetaDialog> {
  late final _tags = TextEditingController(
    text: widget.initial.tags.join(', '),
  );
  late PoolDifficulty? _difficulty = widget.initial.difficulty;
  late final _category = TextEditingController(
    text: widget.initial.category ?? '',
  );

  @override
  void dispose() {
    _tags.dispose();
    _category.dispose();
    super.dispose();
  }

  List<String> get _parsed {
    final seen = <String>{};
    return [
      for (final raw in _tags.text.split(','))
        if (raw.trim() case final tag when tag.isNotEmpty)
          if (seen.add(tag.toLowerCase())) tag,
    ];
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Room for the floating label of the first field.
          const SizedBox(height: QuizmoSpace.sm),
          TextField(
            key: const ValueKey('pool-tags'),
            controller: _tags,
            decoration: InputDecoration(
              labelText: widget.bulk
                  ? context.tr('Tags hinzufügen (mit Komma getrennt)')
                  : context.tr('Tags / Themen (mit Komma getrennt)'),
              helperText: widget.knownTags.isEmpty
                  ? null
                  : context.tr('Vorhanden: {0}', [widget.knownTags.join(', ')]),
              helperMaxLines: 3,
            ),
          ),
          const SizedBox(height: QuizmoSpace.md),
          DropdownButtonFormField<PoolDifficulty?>(
            key: const ValueKey('pool-difficulty'),
            initialValue: _difficulty,
            decoration: InputDecoration(labelText: context.tr('Schwierigkeit')),
            items: [
              DropdownMenuItem(
                child: Text(
                  widget.bulk
                      ? context.tr('Unverändert')
                      : context.tr('Keine Angabe'),
                ),
              ),
              for (final difficulty in PoolDifficulty.values)
                DropdownMenuItem(
                  value: difficulty,
                  child: Text(context.tr(difficulty.labelKey)),
                ),
            ],
            onChanged: (value) => setState(() => _difficulty = value),
          ),
          const SizedBox(height: QuizmoSpace.md),
          CategoryField(
            key: const ValueKey('pool-category'),
            controller: _category,
            categories: widget.categories,
            label: context.tr('Kategorie'),
            helperText: widget.bulk
                ? context.tr('Leer lassen, um die Kategorie nicht zu ändern.')
                : null,
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.tr('Abbrechen')),
      ),
      FilledButton(
        key: const ValueKey('pool-meta-save'),
        onPressed: () => Navigator.pop(
          context,
          _PoolMeta(_parsed, _difficulty, _category.text.trim()),
        ),
        child: Text(context.tr('Speichern')),
      ),
    ],
  );
}

class _RandomQuizDialog extends StatefulWidget {
  const _RandomQuizDialog({
    required this.tags,
    required this.filter,
    required this.onlyUnused,
    required this.available,
  });

  final List<String> tags;
  final PoolFilter filter;
  final bool onlyUnused;
  final int available;

  @override
  State<_RandomQuizDialog> createState() => _RandomQuizDialogState();
}

class _RandomQuizDialogState extends State<_RandomQuizDialog> {
  final _name = TextEditingController();
  final _count = TextEditingController(text: '10');
  late final _perTag = {
    for (final tag in widget.tags) tag: TextEditingController(),
  };
  late bool _onlyUnused = widget.onlyUnused;

  @override
  void dispose() {
    _name.dispose();
    _count.dispose();
    for (final controller in _perTag.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_name.text.isEmpty) _name.text = context.tr('Zufallsquiz');
  }

  int? get _total => int.tryParse(_count.text.trim());

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.tr('Zufallsquiz erstellen')),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Room for the floating label of the first field.
            const SizedBox(height: QuizmoSpace.sm),
            TextField(
              key: const ValueKey('random-name'),
              controller: _name,
              decoration: InputDecoration(labelText: context.tr('Name')),
            ),
            const SizedBox(height: QuizmoSpace.md),
            TextField(
              key: const ValueKey('random-count'),
              controller: _count,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: context.tr('Anzahl Fragen'),
                helperText: widget.filter.isEmpty
                    ? null
                    : context.tr(
                        'Es gelten die Suche und Filter der Poolansicht ({0} Fragen).',
                        [widget.available],
                      ),
                helperMaxLines: 2,
              ),
              onChanged: (_) => setState(() {}),
            ),
            if (_perTag.isNotEmpty) ...[
              const SizedBox(height: QuizmoSpace.md),
              Text(
                context.tr('Themenverteilung (optional, Fragen pro Tag)'),
                style: Theme.of(context).textTheme.titleSmall,
              ),
              for (final MapEntry(key: tag, value: controller)
                  in _perTag.entries)
                Padding(
                  padding: const EdgeInsets.only(top: QuizmoSpace.md),
                  child: TextField(
                    key: ValueKey('random-tag-$tag'),
                    controller: controller,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: tag),
                  ),
                ),
            ],
            CheckboxListTile(
              key: const ValueKey('random-only-unused'),
              contentPadding: EdgeInsets.zero,
              value: _onlyUnused,
              onChanged: (value) =>
                  setState(() => _onlyUnused = value ?? false),
              title: Text(
                context.tr('Nur Fragen, die noch in keinem Quiz waren'),
              ),
            ),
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
        key: const ValueKey('random-create'),
        onPressed: (_total ?? 0) > 0 && _name.text.trim().isNotEmpty
            ? () => Navigator.pop(context, (
                _name.text.trim(),
                RandomQuizPlan(
                  count: _total!,
                  filter: widget.filter,
                  onlyUnused: _onlyUnused,
                  perTag: {
                    for (final MapEntry(key: tag, value: controller)
                        in _perTag.entries)
                      if (int.tryParse(controller.text.trim()) case final n?
                          when n > 0)
                        tag: n,
                  },
                ),
              ))
            : null,
        child: Text(context.tr('Erstellen')),
      ),
    ],
  );
}

/// The pool difficulty of a suggestion.
PoolDifficulty difficultyOf(SuggestedDifficulty suggested) =>
    switch (suggested) {
      SuggestedDifficulty.easy => PoolDifficulty.easy,
      SuggestedDifficulty.medium => PoolDifficulty.medium,
      SuggestedDifficulty.hard => PoolDifficulty.hard,
    };

/// "3 Spiele · 62 % richtig · Ø 12 s · oft falsch: Paris · Vorschlag: Mittel"
/// for [stats] (#104), `null` before the first game.
String? statsLine(BuildContext context, QuestionStats stats) {
  if (stats.isEmpty) return null;
  return [
    context.tr('{0} Spiele', [stats.games]),
    if (stats.hitRate case final rate?)
      context.tr('{0} % richtig', [(rate * 100).round()]),
    if (stats.averageTime case final time?)
      context.tr('Ø {0} s', [(time.inMilliseconds / 1000).toStringAsFixed(1)]),
    if (stats.mostCommonWrongAnswer case final wrong?)
      context.tr('oft falsch: {0}', [wrong]),
    if (stats.thumbsUp + stats.thumbsDown > 0)
      context.tr('{0} Daumen hoch, {1} runter', [
        stats.thumbsUp,
        stats.thumbsDown,
      ]),
    if (stats.suggestedDifficulty case final suggested?)
      context.tr('Vorschlag: {0}', [
        context.tr(difficultyOf(suggested).labelKey),
      ]),
  ].join(' · ');
}

/// [pool] synced with [quizzes] (content signatures of every question,
/// media included, are slow for big libraries), in the background.
Future<({QuestionPool pool, int added, int updated})> _syncInBackground(
  QuestionPool pool,
  List<Quiz> quizzes,
) {
  final now = DateTime.now().toUtc();
  return runInBackground(
    () => pool.syncFrom(quizzes, createId: () => newId('pool'), now: now),
  );
}
