/// Responsive editor for one reusable quiz.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../common/palette_color_picker.dart';
import '../../l10n/app_localizations.dart';
import '../../settings/settings_page.dart';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/data/quiz_repository.dart';
import '../../../core/data/quiz_history.dart';
import '../../../core/models/models.dart';
import '../../common/adaptive_layout.dart';
import 'collab_owner.dart';
import 'editor_link.dart';
import 'quiz_history_access.dart';
import 'quiz_versions_dialog.dart';
import 'jeopardy_board_editor.dart';
import 'bulk_edit_dialog.dart';
import 'meme_sets_editor_panel.dart';
import 'design_editor_panel.dart';
import 'joker_editor_panel.dart';
import 'slides_editor_panel.dart';
import 'question_editor.dart';
import 'quiz_editor_cubit.dart';
import 'selection_dropdown.dart';
import '../pool/pool_categories.dart';
import '../pool/question_pool_page.dart';
import '../preview/quiz_preview_page.dart';

enum _QuizFormatKind { standard, jeopardy, poker, snowflake, knockout, meme }

/// Lets the host edit [quiz] and returns its saved replacement.
class QuizEditorPage extends StatelessWidget {
  /// Creates an editor with [repository] and stable identifiers from [createId].
  const QuizEditorPage({
    required this.repository,
    required this.quiz,
    required this.createId,
    this.link,
    super.key,
  });

  /// A collaborator's connection to the owner's session (#93).
  final EditorLink? link;

  /// Persistent local library receiving the saved quiz.
  final QuizRepository repository;

  /// Quiz definition opened by the editor.
  final Quiz quiz;

  /// Generates collision-resistant IDs for new teams and questions.
  final String Function() createId;

  @override
  Widget build(BuildContext context) => BlocProvider(
    create: (_) => QuizEditorCubit(
      repository: repository,
      quiz: quiz,
      history: historyFor(repository),
      link: link,
    ),
    child: _QuizEditorView(createId: createId, repository: repository),
  );
}

class _QuizEditorView extends StatefulWidget {
  const _QuizEditorView({required this.createId, required this.repository});

  final String Function() createId;
  final QuizRepository repository;

  @override
  State<_QuizEditorView> createState() => _QuizEditorViewState();
}

class _QuizEditorViewState extends State<_QuizEditorView> {
  late final TextEditingController _nameController;
  late final TextEditingController _descriptionController;
  late final TextEditingController _categoryController;

  @override
  void initState() {
    super.initState();
    final quiz = context.read<QuizEditorCubit>().state.draft;
    _nameController = TextEditingController(text: quiz.name);
    _descriptionController = TextEditingController(text: quiz.description);
    _categoryController = TextEditingController(text: quiz.category);
    // Category fields also offer the categories of the question pool.
    unawaited(PoolCategories.load());
  }

  /// Sharing this quiz for editing together (#93), while it runs.
  CollabOwner? _sharing;

  Future<void> _share(BuildContext context) async {
    final cubit = context.read<QuizEditorCubit>();
    final owner = _sharing ??= CollabOwner(
      cubit: cubit,
      repository: widget.repository,
    );
    await showDialog<void>(
      context: context,
      builder: (_) => CollabShareDialog(owner: owner, onStop: _stopSharing),
    );
    if (mounted) setState(() {});
  }

  Future<void> _stopSharing() async {
    final owner = _sharing;
    _sharing = null;
    if (owner == null) return;
    await owner.stop();
    // One version for everything the others changed.
    if (mounted) await context.read<QuizEditorCubit>().save();
    if (mounted) setState(() {});
  }

  /// The text fields follow an undone or restored draft.
  void _syncFields(Quiz draft) {
    void sync(TextEditingController controller, String value) {
      if (controller.text != value) controller.text = value;
    }

    sync(_nameController, draft.name);
    sync(_descriptionController, draft.description);
    sync(_categoryController, draft.category);
  }

  Future<void> _showVersions(BuildContext context) async {
    final cubit = context.read<QuizEditorCubit>();
    final messenger = ScaffoldMessenger.of(context);
    final QuizHistory history;
    try {
      history = await cubit.history.load();
    } on Object catch (error) {
      messenger.showSnackBar(SnackBar(content: Text('$error')));
      return;
    }
    if (!context.mounted) return;
    final version = await showDialog<QuizVersion>(
      context: context,
      builder: (context) => QuizVersionsDialog(
        versions: history.versionsOf(cubit.state.draft.id),
      ),
    );
    if (version == null || !context.mounted) return;
    try {
      final restored = history.restoreVersion(version);
      cubit.replaceDraft(restored.copyWith(id: cubit.state.draft.id));
      _syncFields(cubit.state.draft);
      // Restoring saves a new version; the history stays as it was.
      await cubit.save();
    } on Object catch (error) {
      messenger.showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  @override
  void dispose() {
    unawaited(_sharing?.stop());
    _nameController.dispose();
    _descriptionController.dispose();
    _categoryController.dispose();
    super.dispose();
  }

  @override
  Widget build(
    BuildContext context,
  ) => BlocBuilder<QuizEditorCubit, QuizEditorState>(
    builder: (context, state) {
      final cubit = context.read<QuizEditorCubit>();
      final formatKind = switch (state.draft.format) {
        StandardFormat() => _QuizFormatKind.standard,
        JeopardyFormat() => _QuizFormatKind.jeopardy,
        PokerFormat() => _QuizFormatKind.poker,
        SnowflakeFormat() => _QuizFormatKind.snowflake,
        KnockoutFormat() => _QuizFormatKind.knockout,
        MemeFormat() => _QuizFormatKind.meme,
      };
      // Changes of the others in a shared session reach the text fields too.
      if (cubit.link != null &&
          (_nameController.text != state.draft.name ||
              _descriptionController.text != state.draft.description ||
              _categoryController.text != state.draft.category)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _syncFields(cubit.state.draft);
        });
      }

      void undo() {
        cubit.undo();
        _syncFields(cubit.state.draft);
      }

      void redo() {
        cubit.redo();
        _syncFields(cubit.state.draft);
      }

      return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyZ, control: true): undo,
          const SingleActivator(LogicalKeyboardKey.keyZ, meta: true): undo,
          const SingleActivator(LogicalKeyboardKey.keyY, control: true): redo,
          const SingleActivator(
            LogicalKeyboardKey.keyZ,
            control: true,
            shift: true,
          ): redo,
          const SingleActivator(
            LogicalKeyboardKey.keyZ,
            meta: true,
            shift: true,
          ): redo,
        },
        child: Scaffold(
          appBar: AppBar(
            title: Text(context.tr("Edit {0}", [state.draft.name])),
            actions: [
              IconButton(
                key: const ValueKey('editor-undo'),
                tooltip: context.tr('Rückgängig (Strg+Z)'),
                onPressed: state.canUndo ? undo : null,
                icon: const Icon(Icons.undo),
              ),
              IconButton(
                key: const ValueKey('editor-redo'),
                tooltip: context.tr('Wiederherstellen (Strg+Y)'),
                onPressed: state.canRedo ? redo : null,
                icon: const Icon(Icons.redo),
              ),
              if (!(cubit.link?.isRemote ?? false))
                IconButton(
                  key: const ValueKey('editor-share'),
                  tooltip: context.tr('Gemeinsam bearbeiten'),
                  isSelected: _sharing?.running ?? false,
                  onPressed: () => _share(context),
                  icon: const Icon(Icons.group_add_outlined),
                  selectedIcon: const Icon(Icons.groups),
                ),
              IconButton(
                key: const ValueKey('editor-versions'),
                tooltip: context.tr('Versionsverlauf'),
                onPressed: () => _showVersions(context),
                icon: const Icon(Icons.history),
              ),
              const SettingsButton(),
              TextButton.icon(
                onPressed: state.isSaving
                    ? null
                    : () {
                        final draft = cubit.state.draft;
                        final errors = draft.validationErrors();
                        if (errors.isNotEmpty || draft.questions.isEmpty) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                errors.isEmpty
                                    ? context.tr(
                                        'Add a question before previewing.',
                                      )
                                    : errors.map(context.tr).join('\n'),
                              ),
                            ),
                          );
                          return;
                        }
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => QuizPreviewPage(quiz: draft),
                          ),
                        );
                      },
                icon: const Icon(Icons.play_circle_outline),
                label: Text(context.tr('Preview quiz')),
              ),
              TextButton.icon(
                onPressed: state.isSaving ? null : _saveQuiz,
                icon: const Icon(Icons.save_outlined),
                label: Text(context.tr("Save quiz")),
              ),
            ],
          ),
          body: AdaptivePanelGrid(
            // The board needs width: on wide screens it takes the middle column
            // and details and teams move to the narrower outer columns.
            widePanelIndex: state.draft.format is JeopardyFormat ? 2 : null,
            panels: [
              PanelCard(
                title: context.tr("Quiz details"),
                icon: Icons.edit_note_outlined,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _nameController,
                      decoration: InputDecoration(
                        labelText: context.tr("Name"),
                      ),
                      onChanged: (_) => _updateMetadata(cubit),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _descriptionController,
                      decoration: InputDecoration(
                        labelText: context.tr("Description"),
                      ),
                      minLines: 2,
                      maxLines: 4,
                      onChanged: (_) => _updateMetadata(cubit),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _categoryController,
                      decoration: InputDecoration(
                        labelText: context.tr("Category"),
                      ),
                      onChanged: (_) => _updateMetadata(cubit),
                    ),
                    const SizedBox(height: 16),
                    SelectionDropdown<_QuizFormatKind>(
                      label: context.tr("Quiz type"),
                      value: formatKind,
                      items: [
                        DropdownMenuItem(
                          value: _QuizFormatKind.standard,
                          child: Row(
                            children: [
                              Icon(Icons.list_alt),
                              SizedBox(width: 8),
                              Text(context.tr("Standard")),
                            ],
                          ),
                        ),
                        DropdownMenuItem(
                          value: _QuizFormatKind.jeopardy,
                          child: Row(
                            children: [
                              Icon(Icons.grid_view),
                              SizedBox(width: 8),
                              Text(context.tr("Jeopardy")),
                            ],
                          ),
                        ),
                        DropdownMenuItem(
                          value: _QuizFormatKind.poker,
                          child: Row(
                            children: [
                              Icon(Icons.casino_outlined),
                              SizedBox(width: 8),
                              Text(context.tr("Pokerchips")),
                            ],
                          ),
                        ),
                        DropdownMenuItem(
                          value: _QuizFormatKind.snowflake,
                          child: Row(
                            children: [
                              Icon(Icons.ac_unit),
                              SizedBox(width: 8),
                              Text(context.tr("Biggest Snowflake")),
                            ],
                          ),
                        ),
                        DropdownMenuItem(
                          value: _QuizFormatKind.knockout,
                          child: Row(
                            children: [
                              Icon(Icons.favorite_outline),
                              SizedBox(width: 8),
                              Text(context.tr("Knock-out")),
                            ],
                          ),
                        ),
                        DropdownMenuItem(
                          value: _QuizFormatKind.meme,
                          child: Row(
                            children: [
                              Icon(Icons.mood),
                              SizedBox(width: 8),
                              Text(context.tr("Meme-Party")),
                            ],
                          ),
                        ),
                      ],
                      onChanged: (selection) {
                        if (selection == null || selection == formatKind) {
                          return;
                        }
                        switch (selection) {
                          case _QuizFormatKind.standard:
                            cubit.useStandardFormat();
                          case _QuizFormatKind.jeopardy:
                            cubit.useJeopardyFormat();
                          case _QuizFormatKind.poker:
                            cubit.usePokerFormat();
                          case _QuizFormatKind.snowflake:
                            cubit.useSnowflakeFormat();
                          case _QuizFormatKind.knockout:
                            cubit.useKnockoutFormat();
                          case _QuizFormatKind.meme:
                            cubit.useMemeFormat();
                        }
                      },
                    ),
                    if (state.draft.format case StandardFormat(
                      :final revealMode,
                    )) ...[
                      const SizedBox(height: 16),
                      SelectionDropdown<SolutionRevealMode>(
                        label: context.tr('Auflösung'),
                        value: revealMode,
                        items: [
                          DropdownMenuItem(
                            value: SolutionRevealMode.afterEachQuestion,
                            child: Text(context.tr('Nach jeder Frage')),
                          ),
                          DropdownMenuItem(
                            value: SolutionRevealMode.atEnd,
                            child: Text(context.tr('Am Quizende')),
                          ),
                        ],
                        onChanged: (mode) {
                          if (mode != null) {
                            cubit.useStandardFormat(revealMode: mode);
                          }
                        },
                      ),
                      const SizedBox(height: 8),
                      Text(
                        context.tr(
                          'Am Quizende: Lösungen, Bewertungen und Punktestände bleiben für Spieler und TV bis zum Schluss verborgen. Der Spielleiter sieht sie weiterhin.',
                        ),
                      ),
                    ],
                    if (state.draft.format case SnowflakeFormat(
                      :final scoring,
                    )) ...[
                      const SizedBox(height: 16),
                      SelectionDropdown<SnowflakeScoring>(
                        key: const ValueKey('snowflake-scoring'),
                        label: context.tr('Punkte'),
                        value: scoring,
                        items: [
                          DropdownMenuItem(
                            value: SnowflakeScoring.winnerOnly,
                            child: Text(
                              context.tr('Nur die seltenste Antwort'),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          DropdownMenuItem(
                            value: SnowflakeScoring.graded,
                            child: Text(
                              context.tr('Abgestuft nach Seltenheit'),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                        onChanged: (value) {
                          if (value != null) {
                            cubit.useSnowflakeFormat(scoring: value);
                          }
                        },
                      ),
                      const SizedBox(height: 8),
                      Text(
                        context.tr(
                          "Es gibt keine richtige Lösung: Punkte bekommt, wer die Antwort gibt, die am wenigsten Spieler gewählt haben. Abgestuft: Mit jeder Stufe häufigerer Antworten sinkt der Anteil, die häufigste Antwort bekommt nichts. Geben alle dieselbe Antwort, punktet niemand. Möglich sind nur Multiple Choice, Wahr/Falsch, Reihenfolge und Zuordnung.",
                        ),
                      ),
                    ],
                    if (state.draft.format case KnockoutFormat(
                      :final lives,
                    )) ...[
                      const SizedBox(height: 12),
                      TextFormField(
                        key: const ValueKey('knockout-lives'),
                        initialValue: '$lives',
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: context.tr("Leben pro Team (1–99)"),
                        ),
                        onChanged: (value) => cubit.useKnockoutFormat(
                          lives: int.tryParse(value.trim()) ?? 0,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        context.tr(
                          "Jedes Team startet mit dieser Zahl an Leben. Wer falsch oder gar nicht antwortet, verliert eins (bei Buzzer-Fragen nur falsche Versuche). Das letzte Team im Spiel gewinnt. Verlieren alle verbliebenen Teams gleichzeitig ihr letztes Leben, scheidet niemand aus (Stechen). Ausgeschiedene Teams können zum Spaß weiterraten.",
                        ),
                      ),
                    ],
                    if (state.draft.format case PokerFormat(
                      :final startingChips,
                      :final minStake,
                      :final maxStake,
                    )) ...[
                      const SizedBox(height: 12),
                      TextFormField(
                        key: const ValueKey('poker-starting-chips'),
                        initialValue: '$startingChips',
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: context.tr(
                            "Startchips pro Team (1–1000000)",
                          ),
                        ),
                        onChanged: (value) => cubit.usePokerFormat(
                          startingChips: int.tryParse(value) ?? 0,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: TextFormField(
                              key: const ValueKey('poker-min-stake'),
                              initialValue: '$minStake',
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                labelText: context.tr(
                                  "Mindesteinsatz pro Frage",
                                ),
                                helperText: context.tr("0 = Aussetzen erlaubt"),
                              ),
                              onChanged: (value) => cubit.usePokerFormat(
                                minStake: int.tryParse(value.trim()) ?? -1,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              key: const ValueKey('poker-max-stake'),
                              initialValue: maxStake == null ? '' : '$maxStake',
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                labelText: context.tr(
                                  "Höchsteinsatz pro Frage",
                                ),
                                helperText: context.tr("Leer = kein Limit"),
                              ),
                              onChanged: (value) => value.trim().isEmpty
                                  ? cubit.usePokerFormat(clearMaxStake: true)
                                  : cubit.usePokerFormat(
                                      maxStake: int.tryParse(value.trim()) ?? 0,
                                    ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        context.tr(
                          "Jedes Team setzt pro Frage. Richtig: doppelter Einsatz zurück. Falsch oder keine Antwort: Einsatz verloren. 0 Chips = aussetzen, sofern kein Mindesteinsatz gilt. Wer bis zum Schließen weniger setzt, wird auf den Mindesteinsatz angehoben (all-in, wenn die Chips nicht reichen). Mindestens ein Team anlegen.",
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              _TeamsPanel(
                teams: state.draft.teams,
                onAdd: () => _editTeam(cubit),
                onEdit: (team) => _editTeam(cubit, team),
                onRemove: cubit.removeTeam,
              ),
              BulkEditPanel(
                quiz: state.draft,
                onApply: cubit.bulkEditQuestions,
              ),
              SlidesEditorPanel(
                quiz: state.draft,
                createId: widget.createId,
                onSave: cubit.saveSlide,
                onRemove: cubit.removeSlide,
              ),
              DesignEditorPanel(quiz: state.draft, onChanged: cubit.setDesign),
              if (JokerEditorPanel.offersJokers(state.draft.format))
                JokerEditorPanel(
                  quiz: state.draft,
                  onSet: cubit.setJoker,
                  onRemove: cubit.removeJoker,
                ),
              switch (state.draft.format) {
                JeopardyFormat(:final board) => JeopardyBoardEditorPanel(
                  quiz: state.draft,
                  board: board,
                  cubit: cubit,
                  createId: widget.createId,
                ),
                // A Meme-Party plays template sets, not questions (#116).
                final MemeFormat meme => MemeSetsEditorPanel(
                  format: meme,
                  onChanged: cubit.useMemeFormat,
                ),
                StandardFormat() ||
                PokerFormat() ||
                SnowflakeFormat() ||
                KnockoutFormat() => _QuestionsPanel(
                  questions: state.draft.questions,
                  lockedBy: state.lockedBy,
                  format: state.draft.format,
                  onAddTemplate: (template) => _editQuestion(
                    cubit,
                    template.create(widget.createId()),
                    isNew: true,
                  ),
                  onEdit: (question) => _editQuestion(cubit, question),
                  onRemove: cubit.removeQuestion,
                  onReorder: cubit.reorderQuestions,
                  // The question pool (#4): copies in both directions.
                  onAddFromPool: () async {
                    final chosen = await pickFromQuestionPool(context);
                    if (chosen.isEmpty || !mounted) return;
                    for (final question in QuestionPool.copiesForQuiz(chosen, {
                      for (final q in cubit.state.draft.questions) q.id,
                    }, createId: widget.createId)) {
                      cubit.addQuestion(
                        state.draft.format is SnowflakeFormat
                            ? question.withoutSolution()
                            : question,
                      );
                    }
                  },
                ),
              },
              if (state.error case final error?)
                PanelCard(
                  title: context.tr("Cannot save quiz"),
                  icon: Icons.error_outline,
                  child: Text(
                    context.tr(error),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );

  void _updateMetadata(QuizEditorCubit cubit) => cubit.updateMetadata(
    name: _nameController.text,
    description: _descriptionController.text,
    category: _categoryController.text,
  );

  Future<void> _saveQuiz() async {
    final cubit = context.read<QuizEditorCubit>();
    // A collaborator's changes are already with the owner (#93).
    if (cubit.link?.isRemote ?? false) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.tr('Deine Änderungen speichert die App des Besitzers.'),
          ),
        ),
      );
      return;
    }
    final savedQuiz = await cubit.save();
    if (!mounted || savedQuiz == null) return;
    Navigator.of(context).pop(savedQuiz);
  }

  Future<void> _editQuestion(
    QuizEditorCubit cubit,
    Question question, {
    bool isNew = false,
  }) async {
    // In a shared session only one person edits a question at a time (#93).
    if (!isNew) {
      final holder = await cubit.beginQuestionEdit(question.id);
      if (holder != null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                context.tr('{0} bearbeitet diese Frage gerade.', [holder]),
              ),
            ),
          );
        }
        return;
      }
    }
    final Question? edited;
    try {
      edited = await _openQuestionEditor(cubit, question);
    } finally {
      if (!isNew) cubit.endQuestionEdit(question.id);
    }
    if (edited == null || !mounted) return;
    if (isNew) {
      cubit.addQuestion(edited);
    } else {
      cubit.updateQuestion(edited);
    }
  }

  Future<Question?> _openQuestionEditor(
    QuizEditorCubit cubit,
    Question question,
  ) async {
    final edited = await Navigator.of(context).push<Question>(
      MaterialPageRoute<Question>(
        builder: (_) => QuestionEditorPage(
          question: question,
          format: cubit.state.draft.format,
          categories: cubit.state.draft.categories,
        ),
      ),
    );
    return edited;
  }

  Future<void> _editTeam(QuizEditorCubit cubit, [Team? team]) async {
    final edited = await showDialog<Team>(
      context: context,
      builder: (_) => _TeamDialog(
        team: team,
        newId: widget.createId,
        teamCount: cubit.state.draft.teams.length,
      ),
    );
    if (edited == null || !mounted) return;
    if (team == null) {
      cubit.addTeam(edited);
    } else {
      cubit.updateTeam(edited);
    }
  }
}

class _TeamsPanel extends StatelessWidget {
  const _TeamsPanel({
    required this.teams,
    required this.onAdd,
    required this.onEdit,
    required this.onRemove,
  });

  final List<Team> teams;
  final VoidCallback onAdd;
  final ValueChanged<Team> onEdit;
  final ValueChanged<String> onRemove;

  @override
  Widget build(BuildContext context) => PanelCard(
    title: context.tr("Teams (optional)"),
    icon: Icons.groups_outlined,
    trailing: IconButton(
      tooltip: context.tr("Add team"),
      onPressed: onAdd,
      icon: const Icon(Icons.add),
    ),
    child: teams.isEmpty
        ? EmptyHint(context.tr("No teams: this quiz will start in solo mode."))
        : Column(
            children: [
              for (final team in teams)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    backgroundColor: Color(team.colorValue),
                  ),
                  title: Text(team.name),
                  subtitle: Text(team.id),
                  onTap: () => onEdit(team),
                  trailing: IconButton(
                    tooltip: context.tr("Remove {0}", [team.name]),
                    onPressed: () => onRemove(team.id),
                    icon: const Icon(Icons.delete_outline),
                  ),
                ),
            ],
          ),
  );
}

class _QuestionsPanel extends StatefulWidget {
  const _QuestionsPanel({
    required this.questions,
    this.lockedBy = const {},
    required this.format,
    required this.onAddTemplate,
    required this.onEdit,
    required this.onRemove,
    required this.onReorder,
    this.onAddFromPool,
  });

  final List<Question> questions;

  /// Questions somebody else edits right now (#93).
  final Map<String, String> lockedBy;
  final QuizFormat format;
  final ValueChanged<QuestionTemplate> onAddTemplate;
  final ValueChanged<Question> onEdit;
  final ValueChanged<String> onRemove;
  final ReorderCallback onReorder;

  /// Takes copies of pool questions into the quiz.
  final VoidCallback? onAddFromPool;

  @override
  State<_QuestionsPanel> createState() => _QuestionsPanelState();
}

class _QuestionsPanelState extends State<_QuestionsPanel> {
  QuestionTemplate? _selectedTemplate;

  @override
  Widget build(BuildContext context) => PanelCard(
    title: context.tr("Questions"),
    icon: Icons.quiz_outlined,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        QuestionTemplateDropdown(
          value: _selectedTemplate,
          templates: questionTemplatesFor(widget.format),
          onChanged: (template) => setState(() => _selectedTemplate = template),
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: _selectedTemplate == null
                ? null
                : () => widget.onAddTemplate(_selectedTemplate!),
            icon: const Icon(Icons.add),
            label: Text(context.tr("Add question")),
          ),
        ),
        if (widget.onAddFromPool case final add?) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: const ValueKey('add-from-pool'),
              onPressed: add,
              icon: const Icon(Icons.inventory_2_outlined),
              label: Text(context.tr("Aus dem Fragenpool")),
            ),
          ),
        ],
        const SizedBox(height: 12),
        if (widget.questions.isEmpty)
          EmptyHint(context.tr("Add questions before hosting this quiz."))
        else
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            // Our own handle only: the default one would sit on top of the
            // delete button on desktop.
            buildDefaultDragHandles: false,
            itemCount: widget.questions.length,
            onReorderItem: widget.onReorder,
            itemBuilder: (context, index) {
              final question = widget.questions[index];
              return ListTile(
                key: ValueKey(question.id),
                contentPadding: EdgeInsets.zero,
                leading: Icon(switch (question) {
                  MultipleChoiceQuestion() => Icons.checklist,
                  BuzzerQuestion() => Icons.bolt,
                  ShortAnswerQuestion() => Icons.text_fields,
                  OrderingQuestion() => Icons.sort,
                  MatchingQuestion() => Icons.compare_arrows,
                  EstimationQuestion() => Icons.numbers,
                  LocationQuestion() => Icons.place_outlined,
                  ImagePinQuestion() => Icons.ads_click,
                  CreativeQuestion() => Icons.brush_outlined,
                  TrueFalseQuestion() => Icons.rule,
                }),
                title: Text(
                  question.prompt.isEmpty
                      ? context.tr("Untitled question")
                      : markdownToPlain(question.prompt),
                ),
                subtitle: Text(
                  (widget.lockedBy[question.id] == null
                          ? ''
                          : '🔒 ${context.tr('{0} bearbeitet gerade', [widget.lockedBy[question.id]])} · ') +
                      context.tr("{0} · {1} · {2}", [
                        context.tr(question.kindLabel),
                        question.hasTimeLimit
                            ? "${question.timeLimit.inSeconds}s"
                            : context.tr("Ohne Zeitlimit"),
                        switch (widget.format) {
                          StandardFormat() ||
                          SnowflakeFormat() ||
                          KnockoutFormat() ||
                          MemeFormat() => context.tr(
                            question.scoringRule.label,
                          ),
                          PokerFormat() => context.tr(
                            "Gewinn abhängig vom Einsatz",
                          ),
                          JeopardyFormat() => context.tr(
                            "Punkte aus der Zeile",
                          ),
                        },
                      ]),
                ),
                onTap: () => widget.onEdit(question),
                // The text takes the whole width, also on phones; the
                // actions sit in one menu next to the drag handle (#12: the
                // menu moves without dragging).
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ReorderableDragStartListener(
                      index: index,
                      child: const MouseRegion(
                        cursor: SystemMouseCursors.grab,
                        child: Padding(
                          padding: EdgeInsets.all(8),
                          child: Icon(Icons.drag_handle),
                        ),
                      ),
                    ),
                    PopupMenuButton<String>(
                      key: ValueKey('question-menu-${question.id}'),
                      tooltip: context.tr("Frage verwalten"),
                      onSelected: (action) => switch (action) {
                        'up' => widget.onReorder(index, index - 1),
                        'down' => widget.onReorder(index, index + 1),
                        'delete' => widget.onRemove(question.id),
                        _ => widget.onEdit(question),
                      },
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: 'edit',
                          child: Text(context.tr("Bearbeiten")),
                        ),
                        PopupMenuItem(
                          value: 'up',
                          enabled: index > 0,
                          child: Text(context.tr("Nach oben")),
                        ),
                        PopupMenuItem(
                          value: 'down',
                          enabled: index < widget.questions.length - 1,
                          child: Text(context.tr("Nach unten")),
                        ),
                        PopupMenuItem(
                          value: 'delete',
                          child: Text(context.tr("Delete question")),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
      ],
    ),
  );
}

class _TeamDialog extends StatefulWidget {
  const _TeamDialog({
    required this.team,
    required this.newId,
    required this.teamCount,
  });

  final Team? team;
  final String Function() newId;

  /// Number of existing teams; a new team gets the next palette colour.
  final int teamCount;

  @override
  State<_TeamDialog> createState() => _TeamDialogState();
}

class _TeamDialogState extends State<_TeamDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late TeamColor _color;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.team?.name ?? '');
    _color = widget.team == null
        ? TeamColor.forIndex(widget.teamCount)
        : TeamColor.nearest(widget.team!.colorValue);
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.team == null ? context.tr("Add team") : context.tr("Edit team"),
    ),
    content: Form(
      key: _formKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            controller: _nameController,
            decoration: InputDecoration(labelText: context.tr("Team name")),
            validator: (value) => value == null || value.trim().isEmpty
                ? context.tr("Enter a team name.")
                : null,
          ),
          const SizedBox(height: 12),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(context.tr('Teamfarbe')),
          ),
          const SizedBox(height: 8),
          PaletteColorPicker(
            selected: _color,
            keyPrefix: 'team-color',
            onSelected: (color) => setState(() => _color = color),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(context.tr("Cancel")),
      ),
      FilledButton(onPressed: _save, child: Text(context.tr("Save team"))),
    ],
  );

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.of(context).pop(
      Team(
        id: widget.team?.id ?? widget.newId(),
        name: _nameController.text.trim(),
        colorValue: _color.argb,
      ),
    );
  }
}
