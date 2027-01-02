/// Local quiz library and entry point to the editor.
library;

import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../../settings/settings_page.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/data/quiz_repository.dart';
import '../../../core/models/models.dart';
import '../../common/adaptive_layout.dart';
import '../../common/browser_exit_guard.dart';
import '../../common/progress_dialog.dart';
import '../../common/quizmo_theme.dart';
import '../../handover/handover_receive_page.dart';
import '../../handover/handover_send_dialog.dart';
import '../../library_sync/library_sync_service.dart';
import '../../library_sync/library_transfer.dart';
import '../../memes/meme_cleanup_page.dart';
import '../../memes/meme_feedback_page.dart';
import '../../memes/meme_library_access.dart';
import '../../memes/meme_file_transfer.dart' show canPickMemeFolder;
import '../../memes/meme_library_ui.dart';
import '../../selfpaced/self_paced_publish_dialog.dart';
import '../quality_check_view.dart';
import 'quiz_history_access.dart';
import 'trash_dialog.dart';
import 'quiz_editor_page.dart';
import 'quiz_file_transfer.dart';
import 'quiz_library_cubit.dart';
import 'quiz_library_repository.dart';
import '../../memes/meme_look.dart';
import '../../memes/meme_merge_dialog.dart';
import '../../memes/meme_server_access.dart';
import '../../memes/meme_set_sync.dart';

/// Lets the host choose, edit, import, and export a locally stored quiz.
class QuizLibraryPage extends StatelessWidget {
  /// Creates a library page, optionally with test-specific dependencies.
  const QuizLibraryPage({
    this.repository,
    this.createId,
    this.now,
    this.selectForHosting = false,
    super.key,
  });

  /// Optional repository override for widget tests.
  final QuizRepository? repository;

  /// Optional ID generator override for widget tests.
  final String Function()? createId;

  /// Optional clock override for widget tests.
  final DateTime Function()? now;

  /// Whether a card may return its quiz to start a new host session.
  final bool selectForHosting;

  @override
  Widget build(BuildContext context) {
    final ids = createId ?? _newId;
    return BlocProvider(
      create: (_) => QuizLibraryCubit(
        repository: repository ?? createQuizRepository(),
        createId: ids,
        now: now,
        history: historyFor(repository),
      )..load(),
      child: _QuizLibraryView(
        createId: ids,
        now: now ?? DateTime.now,
        selectForHosting: selectForHosting,
      ),
    );
  }
}

/// What the library shows (#116): everything, only quizzes or only meme
/// sets.
enum _LibraryFilter { all, quizzes, memeSets }

class _QuizLibraryView extends StatefulWidget {
  const _QuizLibraryView({
    required this.createId,
    required this.now,
    required this.selectForHosting,
  });

  final String Function() createId;
  final DateTime Function() now;
  final bool selectForHosting;

  @override
  State<_QuizLibraryView> createState() => _QuizLibraryViewState();
}

class _QuizLibraryViewState extends State<_QuizLibraryView> {
  _LibraryFilter filter = _LibraryFilter.all;

  String Function() get createId => widget.createId;
  DateTime Function() get now => widget.now;
  bool get selectForHosting => widget.selectForHosting;

  @override
  void initState() {
    super.initState();
    MemeLibraryAccess.instance.load().ignore();
    // Shows which sets are on the server too, and what changed there.
    MemeServerAccess.instance.loadCatalog().ignore();
    MemeSetSync.instance.start().ignore();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<MemeLibrary?>(
    valueListenable: MemeLibraryAccess.instance.library,
    builder: (context, memes, _) => _build(context, memes),
  );

  Widget _build(
    BuildContext context,
    MemeLibrary? memes,
  ) => BlocConsumer<QuizLibraryCubit, QuizLibraryState>(
    listenWhen: (previous, current) =>
        current.error != null && current.error != previous.error,
    listener: (context, state) {
      if (state.requiredSchemaVersion != null) {
        showDialog<void>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(context.tr("Update Quizmo to import this quiz")),
            content: Text(
              context.tr(
                "This quiz requires a newer version of Quizmo. Update the app, then import this file again. Your quiz library has not been changed.",
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: Text(context.tr("OK")),
              ),
            ],
          ),
        );
      } else {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.tr(state.error!))));
      }
    },
    builder: (context, state) {
      final compact = !formFactorOf(context).isWide;
      return Scaffold(
        appBar: AppBar(
          title: Text(context.tr("Quiz library")),
          actions: [
            if (kIsWeb)
              compact
                  ? IconButton(
                      tooltip: context.tr("Seite verlassen"),
                      onPressed: state.isBusy
                          ? null
                          : () => _leave(context, state.quizzes),
                      icon: const Icon(Icons.exit_to_app),
                    )
                  : TextButton.icon(
                      onPressed: state.isBusy
                          ? null
                          : () => _leave(context, state.quizzes),
                      icon: const Icon(Icons.exit_to_app),
                      label: Text(context.tr("Seite verlassen")),
                    ),
            SettingsButton(
              onExamplesChanged: context.read<QuizLibraryCubit>().load,
            ),
            IconButton(
              key: const ValueKey('library-trash'),
              tooltip: context.tr('Papierkorb'),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) =>
                    TrashDialog(cubit: context.read<QuizLibraryCubit>()),
              ),
              icon: const Icon(Icons.restore_from_trash_outlined),
            ),
            // Bringing quizzes in always sits at the end of the bar:
            // import first, the new quiz as the marked action.
            if (compact)
              IconButton(
                tooltip: context.tr("Import"),
                onPressed: state.isBusy ? null : () => _importQuiz(context),
                icon: const Icon(Icons.file_open_outlined),
              )
            else
              TextButton.icon(
                onPressed: state.isBusy ? null : () => _importQuiz(context),
                icon: const Icon(Icons.file_open_outlined),
                label: Text(context.tr("Import")),
              ),
            // Meme sets (#116): import, create and check for duplicates.
            PopupMenuButton<String>(
              key: const ValueKey('library-memes-menu'),
              tooltip: context.tr('Meme-Sets'),
              // Like "Import" next to it: an icon on a phone, icon and
              // word where there is room.
              icon: compact ? const Icon(Icons.mood) : null,
              borderRadius: BorderRadius.circular(QuizmoRadius.sm),
              child: compact
                  ? null
                  : Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: QuizmoSpace.md,
                        vertical: QuizmoSpace.sm,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.mood,
                            size: 18,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          const SizedBox(width: QuizmoSpace.sm),
                          Text(
                            context.tr('Meme-Sets'),
                            style: Theme.of(context).textTheme.labelLarge
                                ?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                          ),
                        ],
                      ),
                    ),
              onSelected: (action) => switch (action) {
                'zip' => importMemeFiles(
                  context,
                  quizzes: state.quizzes,
                  saveQuizzes: context.read<QuizLibraryCubit>().saveVersions,
                ),
                'folder' => importMemeFiles(
                  context,
                  quizzes: state.quizzes,
                  saveQuizzes: context.read<QuizLibraryCubit>().saveVersions,
                  folder: true,
                ),
                'new' => createMemeSet(
                  context,
                  state.quizzes,
                  context.read<QuizLibraryCubit>().saveVersions,
                ),
                'feedback' => _openMemeFeedback(context, state.quizzes),
                'cleanup' => _openMemeCleanup(context, state.quizzes),
                'merge' => mergeMemeSets(
                  context,
                  quizzes: state.quizzes,
                  saveQuizzes: context.read<QuizLibraryCubit>().saveVersions,
                ),
                _ => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => MemeLook(
                      child: MemeDuplicateCheckPage(
                        quizzes: state.quizzes,
                        saveQuizzes: context
                            .read<QuizLibraryCubit>()
                            .saveVersions,
                      ),
                    ),
                  ),
                ),
              },
              itemBuilder: (context) => [
                PopupMenuItem(
                  value: 'zip',
                  child: Text(context.tr('Meme-Sets importieren (ZIP)')),
                ),
                if (canPickMemeFolder)
                  PopupMenuItem(
                    value: 'folder',
                    child: Text(context.tr('Ordner mit Meme-Sets importieren')),
                  ),
                PopupMenuItem(
                  value: 'new',
                  child: Text(context.tr('Neues Meme-Set')),
                ),
                // Tidying up stands apart from bringing sets in.
                const PopupMenuDivider(),
                PopupMenuItem(
                  value: 'cleanup',
                  child: Text(context.tr('Meme-Vorlagen aufräumen')),
                ),
                PopupMenuItem(
                  value: 'merge',
                  enabled:
                      (MemeLibraryAccess.instance.library.value?.sets.length ??
                          0) >
                      1,
                  child: Text(context.tr('Meme-Sets zusammenfassen')),
                ),
                PopupMenuItem(
                  value: 'feedback',
                  child: Text(context.tr('Vorlagen-Feedback ansehen')),
                ),
                PopupMenuItem(
                  value: 'duplicates',
                  child: Text(
                    context.tr('Alle Meme-Bilder nach Duplikaten durchsuchen'),
                  ),
                ),
              ],
            ),
            const SizedBox(width: QuizmoSpace.xs),
            IconButton.filled(
              // The bar gives its icons the text colour; this one sits
              // on a fill.
              style: IconButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.primary,
                foregroundColor: Theme.of(context).colorScheme.onPrimary,
              ),
              tooltip: context.tr("Create quiz"),
              onPressed: state.isBusy ? null : () => _createQuiz(context),
              icon: const Icon(Icons.add),
            ),
            const SizedBox(width: QuizmoSpace.sm),
          ],
        ),
        body: state.isLoading
            ? const Center(child: CircularProgressIndicator())
            : LayoutBuilder(
                builder: (context, constraints) {
                  // One readable column: a library is scanned from top
                  // to bottom, not across.
                  final side = ((constraints.maxWidth - _maxListWidth) / 2)
                      .clamp(QuizmoSpace.lg, double.infinity);
                  // Built in full, as before: a quiz further down stays
                  // findable (search in page, screen readers).
                  return SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                      side,
                      QuizmoSpace.lg,
                      side,
                      QuizmoSpace.xxl,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (kIsWeb) ...[
                          const _BrowserStorageNotice(),
                          const SizedBox(height: QuizmoSpace.lg),
                        ],
                        // What to show (#116): everything, quizzes or
                        // meme sets.
                        Wrap(
                          spacing: QuizmoSpace.sm,
                          runSpacing: QuizmoSpace.xs,
                          children: [
                            for (final (value, label) in [
                              (_LibraryFilter.all, 'Alle'),
                              (_LibraryFilter.quizzes, 'Quizze'),
                              (_LibraryFilter.memeSets, 'Meme-Sets'),
                            ])
                              ChoiceChip(
                                key: ValueKey('library-filter-${value.name}'),
                                label: Text(context.tr(label)),
                                selected: filter == value,
                                onSelected: (_) =>
                                    setState(() => filter = value),
                              ),
                            // A browser gets here through the link itself.
                            if (handoverSupported)
                              ActionChip(
                                key: const ValueKey('library-receive'),
                                avatar: const Icon(Icons.move_down, size: 18),
                                label: Text(
                                  context.tr('Von einem Gerät empfangen'),
                                ),
                                onPressed: () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => HandoverReceivePage(
                                      library: context.read<QuizLibraryCubit>(),
                                    ),
                                  ),
                                ),
                              ),
                            // Everything at once (#222, #224).
                            ActionChip(
                              key: const ValueKey('library-all'),
                              avatar: const Icon(Icons.sync, size: 18),
                              label: Text(context.tr('Ganze Bibliothek …')),
                              onPressed: () => _wholeLibrary(context),
                            ),
                          ],
                        ),
                        const SizedBox(height: QuizmoSpace.lg),
                        // A Meme-Party needs no quiz: the sets are chosen
                        // in the next step.
                        if (selectForHosting &&
                            filter != _LibraryFilter.quizzes) ...[
                          Card(
                            child: ListTile(
                              key: const ValueKey('host-quick-meme-party'),
                              leading: const Icon(Icons.mood),
                              title: Text(
                                context.tr('Meme-Party ohne Quiz starten'),
                              ),
                              subtitle: Text(
                                context.tr(
                                  'Wähle nur die Meme-Sets, dann geht es los. {0} Runden mit den Standardzeiten.',
                                  [const MemeFormat().rounds],
                                ),
                              ),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: state.isBusy
                                  ? null
                                  : () => _hostQuickMemeParty(context),
                            ),
                          ),
                          const SizedBox(height: QuizmoSpace.md),
                        ],
                        if (filter != _LibraryFilter.quizzes &&
                            memes != null) ...[
                          // What players said about templates waits here
                          // until the host reacts (#140).
                          if (memeFeedbackCounts(memes)
                              case (:final bad, :final proposals)
                              when bad + proposals > 0)
                            Padding(
                              padding: const EdgeInsets.only(
                                bottom: QuizmoSpace.md,
                              ),
                              child: Card(
                                child: ListTile(
                                  key: const ValueKey('meme-feedback-notice'),
                                  leading: const Icon(
                                    Icons.rate_review_outlined,
                                  ),
                                  title: Text(context.tr('Vorlagen-Feedback')),
                                  subtitle: Text(
                                    context.tr(
                                      '{0} schlecht bewertet · {1} Feldvorschläge',
                                      [bad, proposals],
                                    ),
                                  ),
                                  trailing: const Icon(Icons.chevron_right),
                                  onTap: () =>
                                      _openMemeFeedback(context, state.quizzes),
                                ),
                              ),
                            ),
                          for (final set in memes.sortedSets) ...[
                            MemeSetCard(
                              set: set,
                              library: memes,
                              quizzes: state.quizzes,
                              saveQuizzes: context
                                  .read<QuizLibraryCubit>()
                                  .saveVersions,
                            ),
                            const SizedBox(height: QuizmoSpace.md),
                          ],
                          if (memes.trashedSets.isNotEmpty) ...[
                            _DeletedMemeSets(memes: memes),
                            const SizedBox(height: QuizmoSpace.md),
                          ],
                          if (filter == _LibraryFilter.memeSets &&
                              memes.sets.isEmpty)
                            _EmptyMemeSets(
                              onImport: () => importMemeFiles(
                                context,
                                quizzes: state.quizzes,
                                saveQuizzes: context
                                    .read<QuizLibraryCubit>()
                                    .saveVersions,
                              ),
                              onCreate: () => createMemeSet(
                                context,
                                state.quizzes,
                                context.read<QuizLibraryCubit>().saveVersions,
                              ),
                            ),
                        ],
                        if (filter != _LibraryFilter.memeSets)
                          for (final quiz in state.quizzes) ...[
                            _QuizCard(
                              quiz: quiz,
                              isBusy: state.isBusy,
                              onHost: selectForHosting
                                  ? () => _hostQuiz(context, quiz)
                                  : null,
                              onEdit: () => _editQuiz(context, quiz),
                              onExport: () => _exportQuiz(context, quiz),
                              onDelete: () => _deleteQuiz(context, quiz),
                            ),
                            const SizedBox(height: QuizmoSpace.md),
                          ],
                        if (state.quizzes.isEmpty &&
                            filter != _LibraryFilter.memeSets)
                          _EmptyLibrary(
                            isBusy: state.isBusy,
                            onCreate: () => _createQuiz(context),
                            onImport: () => _importQuiz(context),
                          ),
                      ],
                    ),
                  );
                },
              ),
      );
    },
  );

  /// Widest the list of quizzes gets on a desktop.
  static const double _maxListWidth = 960;

  Future<void> _createQuiz(BuildContext context) {
    final timestamp = now().toUtc();
    return _openEditor(
      context,
      Quiz(
        id: createId(),
        name: context.tr('Untitled quiz'),
        description: context.tr('A new Quizmo quiz.'),
        category: context.tr('General knowledge'),
        createdAt: timestamp,
        updatedAt: timestamp,
      ),
      isNew: true,
    );
  }

  Future<void> _leave(BuildContext context, List<Quiz> quizzes) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.tr("Quizzes vor dem Verlassen exportieren?")),
        content: Text(
          context.tr(
            "Die Quizzes bleiben im Browser gespeichert. Für eine Sicherung kannst du sie jetzt in der Bibliothek exportieren.",
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, 'cancel'),
            child: Text(context.tr("Abbrechen")),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, 'leave'),
            child: Text(context.tr("Ohne Export verlassen")),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, 'export'),
            child: Text(context.tr("Quizzes exportieren")),
          ),
        ],
      ),
    );
    if (!context.mounted) return;
    if (choice == 'leave') leaveBrowserPage();
    if (choice == 'export') {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(context.tr("Quizzes exportieren")),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final quiz in quizzes)
                    ListTile(
                      title: Text(quiz.name),
                      trailing: IconButton(
                        tooltip: context.tr("Export including media"),
                        icon: const Icon(Icons.download),
                        onPressed: () => _exportQuiz(context, quiz),
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(context.tr("Zurück")),
            ),
            TextButton(
              onPressed: leaveBrowserPage,
              child: Text(context.tr("Seite verlassen")),
            ),
          ],
        ),
      );
    }
  }

  Future<void> _editQuiz(BuildContext context, Quiz quiz) =>
      _openEditor(context, quiz);

  /// The start gate of a hosted game (#5): the quality check runs first.
  /// Blocking errors keep the quiz here, warnings must be confirmed, and a
  /// finding the host picks opens the editor at the affected place.
  Future<void> _hostQuiz(BuildContext context, Quiz quiz) async {
    final choice = await confirmQuizStart(context, quiz);
    if (!context.mounted) return;
    if (choice.fix case final part?) {
      await _openEditor(context, quiz, focus: part);
      return;
    }
    if (choice.start) Navigator.of(context).pop(quiz);
  }

  /// Hands back a Meme-Party that is not in the library and has no sets yet;
  /// `prepareMemeHosting` asks for them before every Meme-Party.
  void _hostQuickMemeParty(BuildContext context) {
    final timestamp = now().toUtc();
    Navigator.of(context).pop(
      Quiz(
        id: createId(),
        name: context.tr('Meme-Party'),
        description: context.tr('Meme-Party ohne Quiz starten'),
        category: context.tr('Meme-Party'),
        createdAt: timestamp,
        updatedAt: timestamp,
        format: const MemeFormat(),
      ),
    );
  }

  Future<void> _openEditor(
    BuildContext context,
    Quiz quiz, {
    bool isNew = false,
    QuizPart? focus,
  }) async {
    final repository = context.read<QuizLibraryCubit>().repository;
    final saved = await Navigator.of(context).push<Quiz>(
      MaterialPageRoute<Quiz>(
        builder: (_) => QuizEditorPage(
          repository: repository,
          quiz: quiz,
          createId: createId,
          isNew: isNew,
          focus: focus,
        ),
      ),
    );
    if (!context.mounted || saved == null) return;
    await context.read<QuizLibraryCubit>().load();
  }

  Future<void> _openMemeFeedback(BuildContext context, List<Quiz> quizzes) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => MemeLook(
            child: MemeFeedbackPage(
              quizzes: quizzes,
              saveQuizzes: context.read<QuizLibraryCubit>().saveVersions,
            ),
          ),
        ),
      );

  Future<void> _openMemeCleanup(BuildContext context, List<Quiz> quizzes) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => MemeLook(
            child: MemeCleanupPage(
              quizzes: quizzes,
              saveQuizzes: context.read<QuizLibraryCubit>().saveVersions,
            ),
          ),
        ),
      );

  /// Sync, export or import of everything (#222, #224).
  Future<void> _wholeLibrary(BuildContext context) async {
    final cubit = context.read<QuizLibraryCubit>();
    final action = await askLibraryAction(context);
    if (action == null || !context.mounted) return;
    final service = await LibrarySyncService.device(
      quizzes: cubit.repository,
      history: cubit.history,
    );
    if (!context.mounted) return;
    switch (action) {
      case LibraryAction.send:
        await sendLibraryToDevice(context, service);
      case LibraryAction.export:
        await exportLibrary(context, service);
      case LibraryAction.import:
        if (await importLibrary(context, service)) await cubit.load();
    }
  }

  Future<void> _importQuiz(BuildContext context) async {
    try {
      final file = await pickQuizFile(
        dialogTitle: context.tr('Import Quizmo quiz (including media)'),
      );
      if (!context.mounted || file == null) return;
      final cubit = context.read<QuizLibraryCubit>();
      // A bar shows that a large import is still running (#125).
      final imported = await runWithProgress(
        context,
        title: context.tr('Quiz wird importiert'),
        work: (step) async {
          step('Datei wird gelesen');
          final contents = await file.read();
          return cubit.importContents(contents);
        },
      );
      if (!context.mounted || imported == null) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.tr("Imported \"{0}\".", [imported.name])),
        ),
      );
    } on Object catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.tr("Could not import quiz: {0}", [context.tr('$error')]),
          ),
        ),
      );
    }
  }

  Future<void> _exportQuiz(BuildContext context, Quiz quiz) async {
    // A Meme-Party travels as a ZIP with its sets (#116).
    if (quiz.format case MemeFormat(:final sets)) {
      final library = await MemeLibraryAccess.instance.load();
      if (!context.mounted) return;
      await exportMemeSets(context, [
        for (final ref in sets)
          library.sets[ref.id] ??
              MemeSet(id: ref.id, versionId: ref.versionId, name: ref.name),
      ], quiz: quiz);
      return;
    }
    try {
      final exported = await exportQuizFile(
        quiz,
        dialogTitle: context.tr('Export Quizmo quiz (including media)'),
      );
      if (!context.mounted || !exported) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.tr("Exported \"{0}\" including media.", [quiz.name]),
          ),
        ),
      );
    } on Object catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.tr("Could not export quiz: {0}", [context.tr('$error')]),
          ),
        ),
      );
    }
  }

  Future<void> _deleteQuiz(BuildContext context, Quiz quiz) async {
    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.tr("Delete quiz?")),
        content: Text(
          context.tr("„{0}“ in den Papierkorb verschieben?", [quiz.name]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(context.tr("Cancel")),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(context.tr("Delete")),
          ),
        ],
      ),
    );
    if (!context.mounted || shouldDelete != true) return;
    await context.read<QuizLibraryCubit>().delete(quiz);
  }
}

/// Tells browser users where their quizzes live.
class _BrowserStorageNotice extends StatelessWidget {
  const _BrowserStorageNotice();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(QuizmoRadius.md),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(QuizmoSpace.lg),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.save_outlined, size: 20, color: scheme.primary),
            const SizedBox(width: QuizmoSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.tr("Quizzes in diesem Browser"),
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: QuizmoSpace.xs),
                  Text(
                    context.tr(
                      "Deine Quizzes bleiben in diesem Browser gespeichert. Exportiere sie als Sicherung, bevor du die Seite verlässt oder Browserdaten löschst. Beim Schließen des Tabs: Abbrechen wählen und hier exportieren.",
                    ),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      height: 1.45,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The meme sets in the trash (#116): quiet lines, restoring as the action
/// of each, emptying the trash apart from them.
class _DeletedMemeSets extends StatelessWidget {
  const _DeletedMemeSets({required this.memes});

  final MemeLibrary memes;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return PanelCard(
      title: context.tr('Gelöschte Meme-Sets'),
      icon: Icons.restore_from_trash_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final set in memes.trashedSets) ...[
            Row(
              children: [
                Icon(
                  Icons.collections_outlined,
                  size: 16,
                  color: scheme.outline,
                ),
                const SizedBox(width: QuizmoSpace.sm),
                Expanded(
                  child: Text(
                    set.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(width: QuizmoSpace.sm),
                TextButton(
                  onPressed: memes.sets.containsKey(set.id)
                      ? null
                      : () => MemeLibraryAccess.instance.update(
                          (l) => l.restoreSet(set.id),
                        ),
                  child: Text(context.tr('Wiederherstellen')),
                ),
              ],
            ),
            const Divider(),
          ],
          const SizedBox(height: QuizmoSpace.sm),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton(
              style: TextButton.styleFrom(foregroundColor: scheme.error),
              onPressed: () =>
                  MemeLibraryAccess.instance.update((l) => l.purgeTrash()),
              child: Text(context.tr('Papierkorb leeren')),
            ),
          ),
        ],
      ),
    );
  }
}

/// The library without meme sets (#116), as its sibling without quizzes:
/// says what to do and offers both ways.
class _EmptyMemeSets extends StatelessWidget {
  const _EmptyMemeSets({required this.onImport, required this.onCreate});

  final VoidCallback onImport;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: QuizmoSpace.xxl),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(QuizmoRadius.lg),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(QuizmoSpace.lg),
                  child: Icon(
                    Icons.mood,
                    size: 32,
                    color: scheme.onPrimaryContainer,
                  ),
                ),
              ),
              const SizedBox(height: QuizmoSpace.xl),
              Text(
                context.tr('Noch keine Meme-Sets'),
                style: theme.textTheme.headlineMedium,
              ),
              const SizedBox(height: QuizmoSpace.sm),
              Text(
                context.tr(
                  'Importiere einen Ordner oder ein ZIP mit Meme-Bildern (Menü mit dem Smiley). Jeder Unterordner wird ein Set.',
                ),
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: QuizmoSpace.xl),
              FilledButton.icon(
                onPressed: onImport,
                icon: const Icon(Icons.file_open_outlined),
                label: Text(context.tr('Meme-Sets importieren (ZIP)')),
              ),
              const SizedBox(height: QuizmoSpace.sm),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(44),
                ),
                onPressed: onCreate,
                icon: const Icon(Icons.add),
                label: Text(context.tr('Neues Meme-Set')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The library before its first quiz: says what to do and offers both ways.
class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary({
    required this.isBusy,
    required this.onCreate,
    required this.onImport,
  });

  final bool isBusy;
  final VoidCallback onCreate;
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: QuizmoSpace.xxl),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(QuizmoRadius.lg),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(QuizmoSpace.lg),
                  child: Icon(
                    Icons.quiz_outlined,
                    size: 32,
                    color: scheme.onPrimaryContainer,
                  ),
                ),
              ),
              const SizedBox(height: QuizmoSpace.xl),
              Text(
                context.tr("No quizzes available"),
                style: theme.textTheme.headlineMedium,
              ),
              const SizedBox(height: QuizmoSpace.sm),
              Text(
                context.tr("Create or import a quiz to get started."),
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: QuizmoSpace.xl),
              FilledButton.icon(
                onPressed: isBusy ? null : onCreate,
                icon: const Icon(Icons.add),
                label: Text(context.tr("Create quiz")),
              ),
              const SizedBox(height: QuizmoSpace.sm),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(44),
                ),
                onPressed: isBusy ? null : onImport,
                icon: const Icon(Icons.file_open_outlined),
                label: Text(
                  context.tr('Import Quizmo quiz (including media)'),
                  textAlign: TextAlign.center,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One quiz of the library: the name first, what it is as quiet details,
/// one marked action and the rest as icons.
class _QuizCard extends StatelessWidget {
  const _QuizCard({
    required this.quiz,
    required this.isBusy,
    required this.onHost,
    required this.onEdit,
    required this.onExport,
    required this.onDelete,
  });

  final Quiz quiz;
  final bool isBusy;
  final VoidCallback? onHost;
  final VoidCallback onEdit;
  final VoidCallback onExport;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    Widget detail(IconData icon, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: scheme.outline),
        const SizedBox(width: QuizmoSpace.xs),
        Flexible(
          child: Text(text, style: quiet, overflow: TextOverflow.ellipsis),
        ),
      ],
    );

    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          quiz.name,
          style: theme.textTheme.titleLarge,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: QuizmoSpace.sm),
        Wrap(
          spacing: QuizmoSpace.lg,
          runSpacing: QuizmoSpace.xs,
          children: [
            detail(switch (quiz.format) {
              StandardFormat() => Icons.list_alt,
              JeopardyFormat() => Icons.grid_view,
              PokerFormat() => Icons.casino_outlined,
              SnowflakeFormat() => Icons.ac_unit,
              KnockoutFormat() => Icons.favorite_outline,
              MemeFormat() => Icons.mood,
            }, context.tr(quiz.format.label)),
            detail(
              Icons.quiz_outlined,
              '${quiz.questions.length} ${context.tr("Questions")}',
            ),
            detail(
              Icons.groups_outlined,
              '${quiz.teams.length} ${context.tr("Teams")}',
            ),
            if (quiz.category.isNotEmpty)
              detail(Icons.sell_outlined, quiz.category),
            detail(
              Icons.history,
              MaterialLocalizations.of(context)
                  .formatShortDate(quiz.updatedAt.toLocal()),
            ),
          ],
        ),
        const SizedBox(height: QuizmoSpace.md),
        Text(
          quiz.description.isEmpty
              ? context.tr("No description.")
              : quiz.description,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: scheme.onSurfaceVariant,
            height: 1.45,
          ),
        ),
        if (quiz.questions.isNotEmpty) ...[
          const SizedBox(height: QuizmoSpace.xs),
          Text(
            context.tr("First question: {0}", [
              markdownToPlain(quiz.questions.first.prompt),
            ]),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(color: scheme.outline),
          ),
        ],
      ],
    );

    // The theme stretches filled buttons; here they stand in a row.
    final buttonStyle = FilledButton.styleFrom(minimumSize: const Size(0, 44));
    final primary = onHost != null
        ? FilledButton.icon(
            style: buttonStyle,
            onPressed: isBusy ? null : onHost,
            icon: const Icon(Icons.play_arrow),
            label: Text(context.tr("Host this quiz")),
          )
        : FilledButton.tonalIcon(
            style: buttonStyle,
            onPressed: isBusy ? null : onEdit,
            icon: const Icon(Icons.edit_outlined),
            label: Text(context.tr("Edit")),
          );
    final secondary = <Widget>[
      if (onHost != null)
        IconButton(
          tooltip: context.tr("Edit"),
          onPressed: isBusy ? null : onEdit,
          icon: const Icon(Icons.edit_outlined),
        ),
      IconButton(
        tooltip: context.tr("Export quiz with media"),
        onPressed: isBusy ? null : onExport,
        icon: const Icon(Icons.file_download_outlined),
      ),
      PopupMenuButton<_QuizAction>(
        onSelected: (action) => switch (action) {
          _QuizAction.edit => onEdit(),
          _QuizAction.export => onExport(),
          _QuizAction.send => sendQuizToDevice(context, quiz),
          _QuizAction.selfPaced => showSelfPacedPublishDialog(context, quiz),
          _QuizAction.delete => onDelete(),
        },
        itemBuilder: (_) => [
          PopupMenuItem(
            value: _QuizAction.edit,
            child: Text(context.tr("Edit")),
          ),
          PopupMenuItem(
            value: _QuizAction.export,
            child: Text(context.tr("Export file")),
          ),
          if (handoverSupported)
            PopupMenuItem(
              value: _QuizAction.send,
              child: Text(context.tr('An Gerät im WLAN senden')),
            ),
          PopupMenuItem(
            value: _QuizAction.selfPaced,
            child: Text(context.tr('Im Selbstlernmodus veröffentlichen')),
          ),
          // Deleting stands apart from the everyday entries.
          const PopupMenuDivider(),
          PopupMenuItem(
            value: _QuizAction.delete,
            child: Row(
              children: [
                Icon(Icons.delete_outline, size: 20, color: scheme.error),
                const SizedBox(width: QuizmoSpace.sm),
                Text(
                  context.tr("Delete"),
                  style: TextStyle(color: scheme.error),
                ),
              ],
            ),
          ),
        ],
      ),
    ];

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        // In the library a quiz opens on a click; when choosing a quiz to
        // host, only the marked button starts it.
        onTap: onHost != null || isBusy ? null : onEdit,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            QuizmoSpace.xl,
            QuizmoSpace.lg,
            QuizmoSpace.md,
            QuizmoSpace.lg,
          ),
          child: LayoutBuilder(
            builder: (context, constraints) => constraints.maxWidth < 560
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: QuizmoSpace.md),
                        child: text,
                      ),
                      const SizedBox(height: QuizmoSpace.lg),
                      Row(
                        children: [
                          Expanded(child: primary),
                          const SizedBox(width: QuizmoSpace.xs),
                          ...secondary,
                        ],
                      ),
                    ],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(child: text),
                      const SizedBox(width: QuizmoSpace.xl),
                      primary,
                      const SizedBox(width: QuizmoSpace.xs),
                      ...secondary,
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

enum _QuizAction { edit, export, send, selfPaced, delete }

String _newId() => DateTime.now().microsecondsSinceEpoch.toRadixString(36);
