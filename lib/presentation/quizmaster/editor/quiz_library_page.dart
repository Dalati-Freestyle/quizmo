/// Local quiz library and entry point to the editor.
library;

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../settings/settings_page.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/data/quiz_repository.dart';
import '../../../core/models/models.dart';
import '../../common/adaptive_layout.dart';
import '../../common/browser_exit_guard.dart';
import '../../memes/meme_library_access.dart';
import '../../memes/meme_file_transfer.dart' show canPickMemeFolder;
import '../../memes/meme_library_ui.dart';
import '../../selfpaced/self_paced_publish_dialog.dart';
import 'quiz_history_access.dart';
import 'trash_dialog.dart';
import 'quiz_editor_page.dart';
import 'quiz_file_transfer.dart';
import 'quiz_library_cubit.dart';
import 'quiz_library_repository.dart';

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
    builder: (context, state) => Scaffold(
      appBar: AppBar(
        title: Text(context.tr("Quiz library")),
        actions: [
          SettingsButton(
            onExamplesChanged: context.read<QuizLibraryCubit>().load,
          ),
          if (kIsWeb)
            TextButton.icon(
              onPressed: state.isBusy
                  ? null
                  : () => _leave(context, state.quizzes),
              icon: const Icon(Icons.exit_to_app),
              label: Text(context.tr("Seite verlassen")),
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
          TextButton.icon(
            onPressed: state.isBusy ? null : () => _importQuiz(context),
            icon: const Icon(Icons.file_open_outlined),
            label: Text(context.tr("Import")),
          ),
          PopupMenuButton<String>(
            key: const ValueKey('library-memes-menu'),
            tooltip: context.tr('Meme-Sets'),
            icon: const Icon(Icons.mood),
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
              _ => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => MemeDuplicateCheckPage(
                    quizzes: state.quizzes,
                    saveQuizzes: context.read<QuizLibraryCubit>().saveVersions,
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
              PopupMenuItem(
                value: 'duplicates',
                child: Text(
                  context.tr('Alle Meme-Bilder nach Duplikaten durchsuchen'),
                ),
              ),
            ],
          ),
          IconButton(
            tooltip: context.tr("Create quiz"),
            onPressed: state.isBusy ? null : () => _createQuiz(context),
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: state.isLoading
          ? const Center(child: CircularProgressIndicator())
          : AdaptivePanelGrid(
              panels: [
                if (kIsWeb)
                  PanelCard(
                    title: context.tr("Quizzes in diesem Browser"),
                    icon: Icons.save_outlined,
                    child: Text(
                      context.tr(
                        "Deine Quizzes bleiben in diesem Browser gespeichert. Exportiere sie als Sicherung, bevor du die Seite verlässt oder Browserdaten löschst. Beim Schließen des Tabs: Abbrechen wählen und hier exportieren.",
                      ),
                    ),
                  ),
                PanelCard(
                  title: context.tr('Anzeigen'),
                  icon: Icons.filter_list,
                  child: Wrap(
                    spacing: 8,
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
                          onSelected: (_) => setState(() => filter = value),
                        ),
                    ],
                  ),
                ),
                if (filter != _LibraryFilter.quizzes && memes != null) ...[
                  for (final set in memes.sortedSets)
                    MemeSetCard(
                      set: set,
                      library: memes,
                      quizzes: state.quizzes,
                      saveQuizzes: context
                          .read<QuizLibraryCubit>()
                          .saveVersions,
                    ),
                  if (memes.trashedSets.isNotEmpty)
                    PanelCard(
                      title: context.tr('Gelöschte Meme-Sets'),
                      icon: Icons.restore_from_trash_outlined,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final set in memes.trashedSets)
                            ListTile(
                              dense: true,
                              title: Text(set.name),
                              trailing: TextButton(
                                onPressed: memes.sets.containsKey(set.id)
                                    ? null
                                    : () => MemeLibraryAccess.instance.update(
                                        (l) => l.restoreSet(set.id),
                                      ),
                                child: Text(context.tr('Wiederherstellen')),
                              ),
                            ),
                          TextButton(
                            onPressed: () => MemeLibraryAccess.instance.update(
                              (l) => l.purgeTrash(),
                            ),
                            child: Text(context.tr('Papierkorb leeren')),
                          ),
                        ],
                      ),
                    ),
                  if (filter == _LibraryFilter.memeSets && memes.sets.isEmpty)
                    PanelCard(
                      title: context.tr('Noch keine Meme-Sets'),
                      icon: Icons.mood,
                      child: EmptyHint(
                        context.tr(
                          'Importiere einen Ordner oder ein ZIP mit Meme-Bildern (Menü mit dem Smiley). Jeder Unterordner wird ein Set.',
                        ),
                      ),
                    ),
                ],
                for (final quiz in state.quizzes)
                  if (filter != _LibraryFilter.memeSets)
                    _QuizCard(
                      quiz: quiz,
                      isBusy: state.isBusy,
                      onHost: selectForHosting
                          ? () => Navigator.of(context).pop(quiz)
                          : null,
                      onEdit: () => _editQuiz(context, quiz),
                      onExport: () => _exportQuiz(context, quiz),
                      onDelete: () => _deleteQuiz(context, quiz),
                    ),
                if (state.quizzes.isEmpty && filter != _LibraryFilter.memeSets)
                  PanelCard(
                    title: context.tr("No quizzes available"),
                    icon: Icons.quiz_outlined,
                    child: EmptyHint(
                      context.tr("Create or import a quiz to get started."),
                    ),
                  ),
              ],
            ),
    ),
  );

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
              child: const Text('Zurück'),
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

  Future<void> _openEditor(BuildContext context, Quiz quiz) async {
    final repository = context.read<QuizLibraryCubit>().repository;
    final saved = await Navigator.of(context).push<Quiz>(
      MaterialPageRoute<Quiz>(
        builder: (_) => QuizEditorPage(
          repository: repository,
          quiz: quiz,
          createId: createId,
        ),
      ),
    );
    if (!context.mounted || saved == null) return;
    await context.read<QuizLibraryCubit>().load();
  }

  Future<void> _importQuiz(BuildContext context) async {
    try {
      final contents = await pickQuizJson(
        dialogTitle: context.tr('Import Quizmo quiz (including media)'),
      );
      if (!context.mounted || contents == null) return;
      final imported = await context.read<QuizLibraryCubit>().importContents(
        contents,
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
  Widget build(BuildContext context) => PanelCard(
    title: quiz.name,
    icon: Icons.quiz_outlined,
    trailing: PopupMenuButton<_QuizAction>(
      onSelected: (action) => switch (action) {
        _QuizAction.edit => onEdit(),
        _QuizAction.export => onExport(),
        _QuizAction.selfPaced => showSelfPacedPublishDialog(context, quiz),
        _QuizAction.delete => onDelete(),
      },
      itemBuilder: (_) => [
        PopupMenuItem(value: _QuizAction.edit, child: Text(context.tr("Edit"))),
        PopupMenuItem(
          value: _QuizAction.export,
          child: Text(context.tr("Export file")),
        ),
        PopupMenuItem(
          value: _QuizAction.selfPaced,
          child: Text(context.tr('Im Selbstlernmodus veröffentlichen')),
        ),
        PopupMenuItem(
          value: _QuizAction.delete,
          child: Text(context.tr("Delete")),
        ),
      ],
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          quiz.description.isEmpty
              ? context.tr("No description.")
              : quiz.description,
        ),
        const SizedBox(height: 12),
        InfoRow(label: context.tr("Category"), value: quiz.category),
        InfoRow(
          label: context.tr("Type"),
          value: context.tr(quiz.format.label),
        ),
        InfoRow(
          label: context.tr("Questions"),
          value: '${quiz.questions.length}',
        ),
        InfoRow(label: context.tr("Teams"), value: '${quiz.teams.length}'),
        if (quiz.questions.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            context.tr("First question: {0}", [
              markdownToPlain(quiz.questions.first.prompt),
            ]),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: isBusy ? null : onExport,
          icon: const Icon(Icons.file_download_outlined),
          label: Text(context.tr("Export quiz with media")),
        ),
        if (onHost != null) ...[
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: isBusy ? null : onHost,
            icon: const Icon(Icons.play_arrow),
            label: Text(context.tr("Host this quiz")),
          ),
        ],
      ],
    ),
  );
}

enum _QuizAction { edit, export, selfPaced, delete }

String _newId() => DateTime.now().microsecondsSinceEpoch.toRadixString(36);
