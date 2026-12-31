/// Responsive editor for one reusable quiz.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../common/palette_color_picker.dart';
import '../../l10n/app_localizations.dart';
import '../../settings/settings_page.dart';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/data/quiz_repository.dart';
import '../../../core/data/quiz_history.dart';
import '../../../core/models/models.dart';
import '../../common/adaptive_layout.dart';
import '../../common/quizmo_theme.dart';
import '../../memes/meme_library_access.dart';
import '../../memes/meme_party_options.dart';
import '../../memes/meme_server_access.dart';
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
import '../table_import/table_import_page.dart';
import '../preview/quiz_preview_page.dart';
import '../quality_check_view.dart';
import '../../../core/engine/quiz_quality.dart';
import 'wrong_penalty_field.dart';

enum _QuizFormatKind { standard, jeopardy, poker, snowflake, knockout, meme }

/// Lets the host edit [quiz] and returns its saved replacement.
class QuizEditorPage extends StatelessWidget {
  /// Creates an editor with [repository] and stable identifiers from [createId].
  const QuizEditorPage({
    required this.repository,
    required this.quiz,
    required this.createId,
    this.link,
    this.isNew = false,
    this.focus,
    super.key,
  });

  /// The part of the quiz to open right away (a finding of the quality
  /// check at the start gate, #5); the editor then also shows the check.
  final QuizPart? focus;

  /// Whether [quiz] is not in the library yet: the editor then shows it as
  /// unsaved from the start.
  final bool isNew;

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
    child: _QuizEditorView(
      createId: createId,
      repository: repository,
      isNew: isNew,
      focus: focus,
    ),
  );
}

class _QuizEditorView extends StatefulWidget {
  const _QuizEditorView({
    required this.createId,
    required this.repository,
    required this.isNew,
    this.focus,
  });

  final String Function() createId;
  final QuizRepository repository;
  final bool isNew;
  final QuizPart? focus;

  @override
  State<_QuizEditorView> createState() => _QuizEditorViewState();
}

class _QuizEditorViewState extends State<_QuizEditorView> {
  late final TextEditingController _nameController;
  late final TextEditingController _descriptionController;
  late final TextEditingController _categoryController;

  /// The quiz as the library holds it, `null` while it was never saved.
  /// Only read to show whether there are unsaved changes.
  Quiz? _saved;

  @override
  void initState() {
    super.initState();
    final quiz = context.read<QuizEditorCubit>().state.draft;
    _saved = widget.isNew ? null : quiz;
    _nameController = TextEditingController(text: quiz.name);
    _descriptionController = TextEditingController(text: quiz.description);
    _categoryController = TextEditingController(text: quiz.category);
    // Category fields also offer the categories of the question pool.
    unawaited(PoolCategories.load());
    if (widget.focus case final part?) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _runQualityCheck(reveal: false);
        _openPart(part);
      });
    }
  }

  /// The last result of the quality check (#5) and the draft it ran on;
  /// `null` until the host asks for the check.
  QualityReport? _quality;
  Quiz? _qualityDraft;

  final _qualityAnchor = _Anchor();
  final _detailsAnchor = _Anchor();
  final _teamsAnchor = _Anchor();
  final _mainAnchor = _Anchor();
  final _slidesAnchor = _Anchor();
  final _designAnchor = _Anchor();
  final _jokersAnchor = _Anchor();

  /// Checks the current draft. Only reads it: nothing is saved or changed,
  /// so the check can run again after every correction.
  void _runQualityCheck({bool reveal = true}) {
    final draft = context.read<QuizEditorCubit>().state.draft;
    setState(() {
      _quality = runQualityCheck(draft);
      _qualityDraft = draft;
    });
    if (!reveal) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _reveal(_qualityAnchor);
    });
  }

  /// Scrolls to [anchor] and moves the keyboard focus there.
  void _reveal(_Anchor anchor) {
    final target = anchor.key.currentContext;
    if (target == null) return;
    unawaited(
      Scrollable.ensureVisible(
        target,
        alignment: 0.05,
        duration: QuizmoMotion.of(context, QuizmoMotion.fast),
      ),
    );
    anchor.focus.requestFocus();
  }

  /// Leads to the question or setting a finding points to.
  void _openPart(QuizPart part) {
    final cubit = context.read<QuizEditorCubit>();
    final draft = cubit.state.draft;
    if (part case QuizQuestionPart(:final questionId)) {
      final question = draft.questions
          .where((question) => question.id == questionId)
          .firstOrNull;
      if (question != null) {
        unawaited(_editQuestion(cubit, question));
        return;
      }
    }
    final anchor = switch (part) {
      QuizDetailsPart() => _detailsAnchor,
      // Chips and lives stand with the quiz type; a board and the sets of
      // a Meme-Party are the main panel.
      QuizFormatPart() => switch (draft.format) {
        JeopardyFormat() || MemeFormat() => _mainAnchor,
        StandardFormat() ||
        PokerFormat() ||
        SnowflakeFormat() ||
        KnockoutFormat() => _detailsAnchor,
      },
      QuizTeamsPart() => _teamsAnchor,
      QuizQuestionsPart() || QuizQuestionPart() => _mainAnchor,
      QuizSlidesPart() => _slidesAnchor,
      QuizJokersPart() => _jokersAnchor,
      QuizDesignPart() => _designAnchor,
    };
    _reveal(anchor.key.currentContext == null ? _detailsAnchor : anchor);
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
    if (mounted) {
      final saved = await context.read<QuizEditorCubit>().save();
      if (saved != null) _saved = saved;
    }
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
      // The media of a version come from the media store (#125).
      final restored = await cubit.history.restoreVersion(history, version);
      if (!context.mounted) return;
      cubit.replaceDraft(restored.copyWith(id: cubit.state.draft.id));
      _syncFields(cubit.state.draft);
      // Restoring saves a new version; the history stays as it was.
      final saved = await cubit.save();
      if (saved != null && mounted) setState(() => _saved = saved);
    } on Object catch (error) {
      messenger.showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  @override
  void dispose() {
    unawaited(_sharing?.stop());
    for (final anchor in [
      _qualityAnchor,
      _detailsAnchor,
      _teamsAnchor,
      _mainAnchor,
      _slidesAnchor,
      _designAnchor,
      _jokersAnchor,
    ]) {
      anchor.focus.dispose();
    }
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

      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      final compact = !formFactorOf(context).isWide;
      final explanation = theme.textTheme.bodySmall?.copyWith(
        color: scheme.onSurfaceVariant,
        height: 1.45,
      );

      void preview() {
        final draft = cubit.state.draft;
        final errors = draft.validationErrors();
        // A Meme-Party has no questions: its sets are what is played.
        final empty = draft.questions.isEmpty && draft.format is! MemeFormat;
        if (errors.isNotEmpty || empty) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                errors.isEmpty
                    ? context.tr('Add a question before previewing.')
                    : errors.map(context.tr).join('\n'),
              ),
            ),
          );
          return;
        }
        void open() => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => QuizPreviewPage(quiz: draft)),
        );
        // A Meme-Party with sets on the server previews like it is hosted:
        // their templates (no pictures) are loaded first. Without a server,
        // or when it cannot be reached, the preview opens as before.
        final server = MemeServerAccess.instance;
        if (draft.format is! MemeFormat) {
          open();
          return;
        }
        unawaited(() async {
          await server.prepare(draft, await MemeLibraryAccess.instance.load());
          await MemePartyStore.instance.load();
          if (context.mounted) open();
        }());
      }

      final undoButton = IconButton(
        key: const ValueKey('editor-undo'),
        tooltip: context.tr('Rückgängig (Strg+Z)'),
        onPressed: state.canUndo ? undo : null,
        icon: const Icon(Icons.undo),
      );
      final redoButton = IconButton(
        key: const ValueKey('editor-redo'),
        tooltip: context.tr('Wiederherstellen (Strg+Y)'),
        onPressed: state.canRedo ? redo : null,
        icon: const Icon(Icons.redo),
      );

      // Saved or not is only known while this editor alone writes the quiz:
      // in a shared session the owner's app saves on its own (#93).
      final tracksSaving = cubit.link == null && !(_sharing?.running ?? false);
      final unsaved =
          tracksSaving &&
          (_saved == null ||
              (!identical(_saved, state.draft) && _saved != state.draft));
      final saveButton = _SaveButton(
        status: state.isSaving
            ? _SaveStatus.saving
            : !tracksSaving
            ? _SaveStatus.unknown
            : unsaved
            ? _SaveStatus.unsaved
            : _SaveStatus.saved,
        onPressed: state.isSaving ? null : _saveQuiz,
      );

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
              if (!compact) ...[undoButton, redoButton, const _BarDivider()],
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
                key: const ValueKey('editor-quality-check'),
                tooltip: context.tr('Qualität prüfen'),
                onPressed: _runQualityCheck,
                icon: const Icon(Icons.fact_check_outlined),
              ),
              IconButton(
                key: const ValueKey('editor-versions'),
                tooltip: context.tr('Versionsverlauf'),
                onPressed: () => _showVersions(context),
                icon: const Icon(Icons.history),
              ),
              const SettingsButton(),
              if (!compact) ...[
                const _BarDivider(),
                TextButton.icon(
                  onPressed: state.isSaving ? null : preview,
                  icon: const Icon(Icons.play_circle_outline),
                  label: Text(context.tr('Preview quiz')),
                ),
                const SizedBox(width: QuizmoSpace.sm),
                saveButton,
                const SizedBox(width: QuizmoSpace.md),
              ],
            ],
          ),
          // On a phone the actions sit where the thumb is; the bar above
          // keeps the title readable.
          bottomNavigationBar: compact
              ? _EditorActionBar(
                  undo: undoButton,
                  redo: redoButton,
                  preview: IconButton(
                    tooltip: context.tr('Preview quiz'),
                    onPressed: state.isSaving ? null : preview,
                    icon: const Icon(Icons.play_circle_outline),
                  ),
                  save: saveButton,
                )
              : null,
          body: _EditorLayout(
            // The board needs width: on wide screens the middle column is
            // twice as wide as the outer ones.
            wideMain: state.draft.format is JeopardyFormat,
            settings: [
              _detailsAnchor.wrap(
                PanelCard(
                  title: context.tr("Quiz details"),
                  icon: Icons.edit_note_outlined,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Room for the floating label of the first field.
                      const SizedBox(height: QuizmoSpace.xs),
                      TextField(
                        controller: _nameController,
                        decoration: InputDecoration(
                          labelText: context.tr("Name"),
                        ),
                        onChanged: (_) => _updateMetadata(cubit),
                      ),
                      const SizedBox(height: QuizmoSpace.md),
                      TextField(
                        controller: _descriptionController,
                        decoration: InputDecoration(
                          labelText: context.tr("Description"),
                        ),
                        minLines: 2,
                        maxLines: 4,
                        onChanged: (_) => _updateMetadata(cubit),
                      ),
                      const SizedBox(height: QuizmoSpace.md),
                      TextField(
                        controller: _categoryController,
                        decoration: InputDecoration(
                          labelText: context.tr("Category"),
                        ),
                        onChanged: (_) => _updateMetadata(cubit),
                      ),
                      const SizedBox(height: QuizmoSpace.xl),
                      SelectionDropdown<_QuizFormatKind>(
                        label: context.tr("Quiz type"),
                        value: formatKind,
                        items: [
                          DropdownMenuItem(
                            value: _QuizFormatKind.standard,
                            child: Row(
                              children: [
                                const Icon(Icons.list_alt),
                                const SizedBox(width: QuizmoSpace.sm),
                                Text(context.tr("Standard")),
                              ],
                            ),
                          ),
                          DropdownMenuItem(
                            value: _QuizFormatKind.jeopardy,
                            child: Row(
                              children: [
                                const Icon(Icons.grid_view),
                                const SizedBox(width: QuizmoSpace.sm),
                                Text(context.tr("Jeopardy")),
                              ],
                            ),
                          ),
                          DropdownMenuItem(
                            value: _QuizFormatKind.poker,
                            child: Row(
                              children: [
                                const Icon(Icons.casino_outlined),
                                const SizedBox(width: QuizmoSpace.sm),
                                Text(context.tr("Pokerchips")),
                              ],
                            ),
                          ),
                          DropdownMenuItem(
                            value: _QuizFormatKind.snowflake,
                            child: Row(
                              children: [
                                const Icon(Icons.ac_unit),
                                const SizedBox(width: QuizmoSpace.sm),
                                Text(context.tr("Biggest Snowflake")),
                              ],
                            ),
                          ),
                          DropdownMenuItem(
                            value: _QuizFormatKind.knockout,
                            child: Row(
                              children: [
                                const Icon(Icons.favorite_outline),
                                const SizedBox(width: QuizmoSpace.sm),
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
                        :final wrongPenalty,
                      )) ...[
                        const SizedBox(height: QuizmoSpace.xl),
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
                        const SizedBox(height: QuizmoSpace.sm),
                        Text(
                          context.tr(
                            'Am Quizende: Lösungen, Bewertungen und Punktestände bleiben für Spieler und TV bis zum Schluss verborgen. Der Spielleiter sieht sie weiterhin.',
                          ),
                          style: explanation,
                        ),
                        const SizedBox(height: QuizmoSpace.xl),
                        WrongPenaltyField(
                          penalty: wrongPenalty,
                          onChanged: cubit.setWrongPenalty,
                        ),
                      ],
                      if (state.draft.format case SnowflakeFormat(
                        :final scoring,
                      )) ...[
                        const SizedBox(height: QuizmoSpace.xl),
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
                        const SizedBox(height: QuizmoSpace.sm),
                        Text(
                          context.tr(
                            "Es gibt keine richtige Lösung: Punkte bekommt, wer die Antwort gibt, die am wenigsten Spieler gewählt haben. Abgestuft: Mit jeder Stufe häufigerer Antworten sinkt der Anteil, die häufigste Antwort bekommt nichts. Geben alle dieselbe Antwort, punktet niemand. Möglich sind nur Multiple Choice, Wahr/Falsch, Reihenfolge und Zuordnung.",
                          ),
                          style: explanation,
                        ),
                      ],
                      if (state.draft.format case KnockoutFormat(
                        :final lives,
                        :final wrongPenalty,
                      )) ...[
                        const SizedBox(height: QuizmoSpace.md),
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
                        const SizedBox(height: QuizmoSpace.sm),
                        Text(
                          context.tr(
                            "Jedes Team startet mit dieser Zahl an Leben. Wer falsch oder gar nicht antwortet, verliert eins (bei Buzzer-Fragen nur falsche Versuche). Das letzte Team im Spiel gewinnt. Verlieren alle verbliebenen Teams gleichzeitig ihr letztes Leben, scheidet niemand aus (Stechen). Ausgeschiedene Teams können zum Spaß weiterraten.",
                          ),
                          style: explanation,
                        ),
                        const SizedBox(height: QuizmoSpace.xl),
                        WrongPenaltyField(
                          penalty: wrongPenalty,
                          onChanged: cubit.setWrongPenalty,
                        ),
                      ],
                      if (state.draft.format case PokerFormat(
                        :final startingChips,
                        :final minStake,
                        :final maxStake,
                      )) ...[
                        const SizedBox(height: QuizmoSpace.md),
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
                        const SizedBox(height: QuizmoSpace.md),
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
                                  helperText: context.tr(
                                    "0 = Aussetzen erlaubt",
                                  ),
                                ),
                                onChanged: (value) => cubit.usePokerFormat(
                                  minStake: int.tryParse(value.trim()) ?? -1,
                                ),
                              ),
                            ),
                            const SizedBox(width: QuizmoSpace.md),
                            Expanded(
                              child: TextFormField(
                                key: const ValueKey('poker-max-stake'),
                                initialValue: maxStake == null
                                    ? ''
                                    : '$maxStake',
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
                                        maxStake:
                                            int.tryParse(value.trim()) ?? 0,
                                      ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: QuizmoSpace.sm),
                        Text(
                          context.tr(
                            "Jedes Team setzt pro Frage. Richtig: doppelter Einsatz zurück. Falsch oder keine Antwort: Einsatz verloren. 0 Chips = aussetzen, sofern kein Mindesteinsatz gilt. Wer bis zum Schließen weniger setzt, wird auf den Mindesteinsatz angehoben (all-in, wenn die Chips nicht reichen). Mindestens ein Team anlegen.",
                          ),
                          style: explanation,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              // A Meme-Party has no teams; left over ones can still go.
              if (state.draft.format is! MemeFormat ||
                  state.draft.teams.isNotEmpty)
                _teamsAnchor.wrap(
                  _TeamsPanel(
                    teams: state.draft.teams,
                    onAdd: () => _editTeam(cubit),
                    onEdit: (team) => _editTeam(cubit, team),
                    onRemove: cubit.removeTeam,
                  ),
                ),
            ],
            main: [
              // What stopped the last save stands where the work happens.
              if (state.error case final error?)
                _SaveError(message: context.tr(error)),
              // The quality check (#5) shows the draft as it was checked;
              // it never changes it.
              if ((_quality, _qualityDraft) case (
                final report?,
                final checked?,
              ))
                _qualityAnchor.wrap(
                  QualityCheckPanel(
                    quiz: checked,
                    report: report,
                    outdated:
                        !identical(checked, state.draft) &&
                        checked != state.draft,
                    onRerun: _runQualityCheck,
                    onClose: () => setState(() {
                      _quality = null;
                      _qualityDraft = null;
                    }),
                    onOpen: (finding) => _openPart(finding.part),
                  ),
                ),
              _mainAnchor.wrap(switch (state.draft.format) {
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
                  // Questions from a CSV or Excel table (#105). The
                  // assistant stores nothing; leaving it changes nothing.
                  onAddFromTable: () async {
                    final messenger = ScaffoldMessenger.of(context);
                    final tr = context.tr;
                    final result = await showTableImport(
                      context,
                      existing: cubit.state.draft.questions,
                      intoQuiz: true,
                      snowflake: cubit.state.draft.format is SnowflakeFormat,
                    );
                    if (result == null || result.rows.isEmpty || !mounted) {
                      return;
                    }
                    final used = {
                      for (final q in cubit.state.draft.questions) q.id,
                    };
                    cubit.addQuestions([
                      for (final row in result.rows)
                        questionWithId(row.question!, () {
                          var id = widget.createId();
                          while (!used.add(id)) {
                            id = widget.createId();
                          }
                          return id;
                        }()),
                    ]);
                    messenger.showSnackBar(
                      SnackBar(
                        content: Text(
                          tr('{0} Fragen importiert.', [result.rows.length]),
                        ),
                      ),
                    );
                  },
                ),
              }),
            ],
            extras: [
              BulkEditPanel(
                quiz: state.draft,
                onApply: cubit.bulkEditQuestions,
              ),
              _slidesAnchor.wrap(
                SlidesEditorPanel(
                  quiz: state.draft,
                  createId: widget.createId,
                  onSave: cubit.saveSlide,
                  onRemove: cubit.removeSlide,
                ),
              ),
              _designAnchor.wrap(
                DesignEditorPanel(
                  quiz: state.draft,
                  onChanged: cubit.setDesign,
                ),
              ),
              if (JokerEditorPanel.offersJokers(state.draft.format))
                _jokersAnchor.wrap(
                  JokerEditorPanel(
                    quiz: state.draft,
                    onSet: cubit.setJoker,
                    onRemove: cubit.removeJoker,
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

/// A place of the editor the quality check can lead to: scrolled into view
/// and given the keyboard focus, so Tab continues inside it.
class _Anchor {
  final key = GlobalKey();
  final focus = FocusNode(skipTraversal: true);

  Widget wrap(Widget child) =>
      Focus(key: key, focusNode: focus, skipTraversal: true, child: child);
}

/// A hairline between groups of actions in the app bar.
class _BarDivider extends StatelessWidget {
  const _BarDivider();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: QuizmoSpace.sm),
    child: SizedBox(
      height: 24,
      child: VerticalDivider(
        width: 1,
        color: Theme.of(context).colorScheme.outlineVariant,
      ),
    ),
  );
}

/// The editor's actions at the bottom of a phone screen.
class _EditorActionBar extends StatelessWidget {
  const _EditorActionBar({
    required this.undo,
    required this.redo,
    required this.preview,
    required this.save,
  });

  final Widget undo;
  final Widget redo;
  final Widget preview;
  final Widget save;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: QuizmoSpace.sm,
            vertical: QuizmoSpace.sm,
          ),
          child: Row(
            children: [
              undo,
              redo,
              preview,
              const SizedBox(width: QuizmoSpace.sm),
              Expanded(child: save),
            ],
          ),
        ),
      ),
    );
  }
}

enum _SaveStatus { unknown, saved, unsaved, saving }

/// "Save quiz", showing at a glance whether there is something to save:
/// filled with a marked disk while changes wait, quiet with a tick when
/// everything is in the library.
class _SaveButton extends StatelessWidget {
  const _SaveButton({required this.status, required this.onPressed});

  final _SaveStatus status;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // The theme stretches filled buttons; in a bar this one keeps its size.
    final style = FilledButton.styleFrom(minimumSize: const Size(0, 40));
    final label = Text(
      context.tr("Save quiz"),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final icon = AnimatedSwitcher(
      duration: QuizmoMotion.of(context, QuizmoMotion.fast),
      child: switch (status) {
        _SaveStatus.saving => SizedBox.square(
          key: const ValueKey('editor-save-busy'),
          dimension: 16,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: scheme.onSurfaceVariant,
          ),
        ),
        _SaveStatus.saved => const Icon(
          Icons.check_circle_outline,
          key: ValueKey('editor-save-clean'),
        ),
        _SaveStatus.unsaved => Badge(
          key: const ValueKey('editor-save-dirty'),
          smallSize: 8,
          backgroundColor: scheme.tertiary,
          child: const Icon(Icons.save_outlined),
        ),
        _SaveStatus.unknown => const Icon(
          Icons.save_outlined,
          key: ValueKey('editor-save-plain'),
        ),
      },
    );
    final button = switch (status) {
      _SaveStatus.unsaved || _SaveStatus.unknown => FilledButton.icon(
        style: style,
        onPressed: onPressed,
        icon: icon,
        label: label,
      ),
      _SaveStatus.saved || _SaveStatus.saving => FilledButton.tonalIcon(
        style: style,
        onPressed: onPressed,
        icon: icon,
        label: label,
      ),
    };
    // The state in words too, not only as icon and fill.
    return switch (status) {
      _SaveStatus.unsaved => Tooltip(
        message: context.tr("Ungespeicherte Änderungen"),
        child: button,
      ),
      _SaveStatus.saved => Tooltip(
        message: context.tr("Alle Änderungen gespeichert"),
        child: button,
      ),
      _SaveStatus.saving || _SaveStatus.unknown => button,
    };
  }
}

/// Why the quiz could not be saved, and so what to fix.
class _SaveError extends StatelessWidget {
  const _SaveError({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      liveRegion: true,
      container: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.errorContainer,
          borderRadius: BorderRadius.circular(QuizmoRadius.lg),
        ),
        child: Padding(
          padding: const EdgeInsets.all(QuizmoSpace.lg),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.error_outline, color: scheme.onErrorContainer),
              const SizedBox(width: QuizmoSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.tr("Cannot save quiz"),
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: scheme.onErrorContainer,
                      ),
                    ),
                    const SizedBox(height: QuizmoSpace.xs),
                    Text(
                      message,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onErrorContainer,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Arranges the editor: what the quiz is ([settings]), its questions
/// ([main]) and the optional parts ([extras]).
///
/// Desktop: three columns with the questions in the wide middle. Tablet:
/// settings and extras left, questions right. Phone: one column with the
/// questions right after the quiz details.
class _EditorLayout extends StatelessWidget {
  const _EditorLayout({
    required this.settings,
    required this.main,
    required this.extras,
    required this.wideMain,
  });

  final List<Widget> settings;
  final List<Widget> main;
  final List<Widget> extras;

  /// Whether the middle column needs as much room as it can get.
  final bool wideMain;

  static const double _gap = QuizmoSpace.lg;

  Widget _column(List<Widget> panels) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final panel in panels) ...[panel, const SizedBox(height: _gap)],
    ],
  );

  /// A column that scrolls on its own, so the question list stays in view
  /// while the settings beside it are long.
  Widget _pane(
    List<Widget> panels, {
    required int flex,
    bool first = false,
    bool last = false,
  }) => Expanded(
    flex: flex,
    child: SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        first ? _gap : _gap / 2,
        _gap,
        last ? _gap : _gap / 2,
        0,
      ),
      child: _column(panels),
    ),
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final factor = formFactorForWidth(constraints.maxWidth);
      return switch (factor) {
        FormFactor.compact => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(_gap, _gap, _gap, 0),
          child: _column([
            settings.first,
            ...main,
            ...settings.skip(1),
            ...extras,
          ]),
        ),
        FormFactor.medium => Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _pane([...settings, ...extras], flex: 4, first: true),
            _pane(main, flex: 5, last: true),
          ],
        ),
        FormFactor.expanded => Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _pane(settings, flex: wideMain ? 2 : 3, first: true),
            _pane(main, flex: wideMain ? 4 : 5),
            _pane(extras, flex: wideMain ? 2 : 3, last: true),
          ],
        ),
      };
    },
  );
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
                    radius: 14,
                    backgroundColor: paintedTeamColor(context, team.colorValue),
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
    this.onAddFromTable,
  });

  /// Imports questions from a CSV or Excel table (#105).
  final VoidCallback? onAddFromTable;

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

  /// What still stops [question] from being played, in the words of the
  /// validation; `null` when it is complete.
  String? _problem(BuildContext context, Question question) {
    if (isBlankMarkdown(question.prompt)) {
      return context.tr("Enter a question prompt.");
    }
    final errors = switch (widget.format) {
      SnowflakeFormat() => question.structureErrors,
      StandardFormat() ||
      JeopardyFormat() ||
      PokerFormat() ||
      KnockoutFormat() ||
      MemeFormat() => question.contentErrors,
    };
    return errors.isEmpty ? null : context.tr(errors.first);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final picker = QuestionTemplateDropdown(
      value: _selectedTemplate,
      templates: questionTemplatesFor(widget.format),
      onChanged: (template) => setState(() => _selectedTemplate = template),
    );
    // The theme stretches filled buttons; these stand next to each other.
    final add = FilledButton.tonalIcon(
      style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
      onPressed: _selectedTemplate == null
          ? null
          : () => widget.onAddTemplate(_selectedTemplate!),
      icon: const Icon(Icons.add),
      label: Text(context.tr("Add question")),
    );
    final fromPool = widget.onAddFromPool == null
        ? null
        : OutlinedButton.icon(
            key: const ValueKey('add-from-pool'),
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
            onPressed: widget.onAddFromPool,
            icon: const Icon(Icons.inventory_2_outlined),
            label: Text(context.tr("Aus dem Fragenpool")),
          );
    return PanelCard(
      title: context.tr("Questions"),
      icon: Icons.quiz_outlined,
      trailing: widget.questions.isEmpty
          ? null
          : _CountBadge(count: widget.questions.length),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          picker,
          const SizedBox(height: QuizmoSpace.sm),
          Wrap(
            spacing: QuizmoSpace.sm,
            runSpacing: QuizmoSpace.sm,
            children: [
              add,
              ?fromPool,
              if (widget.onAddFromTable case final onAddFromTable?)
                OutlinedButton.icon(
                  key: const ValueKey('add-from-table'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 44),
                  ),
                  onPressed: onAddFromTable,
                  icon: const Icon(Icons.table_view_outlined),
                  label: Text(context.tr('Aus Tabelle (CSV/Excel)')),
                ),
            ],
          ),
          const SizedBox(height: QuizmoSpace.lg),
          const Divider(),
          if (widget.questions.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: QuizmoSpace.sm),
              child: EmptyHint(
                context.tr("Add questions before hosting this quiz."),
              ),
            )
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
                final holder = widget.lockedBy[question.id];
                final problem = _problem(context, question);
                final untitled = question.prompt.isEmpty;
                return Material(
                  key: ValueKey(question.id),
                  type: MaterialType.transparency,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(QuizmoRadius.sm),
                    onTap: () => widget.onEdit(question),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: QuizmoSpace.sm,
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Position and kind: what the eye runs down.
                          SizedBox(
                            width: 28,
                            child: Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(
                                '${index + 1}',
                                textAlign: TextAlign.end,
                                style: theme.textTheme.labelLarge?.copyWith(
                                  color: scheme.outline,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: QuizmoSpace.md),
                          Padding(
                            padding: const EdgeInsets.only(top: 1),
                            child: Icon(
                              switch (question) {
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
                              },
                              size: 20,
                              color: scheme.primary,
                            ),
                          ),
                          const SizedBox(width: QuizmoSpace.md),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  untitled
                                      ? context.tr("Untitled question")
                                      : markdownToPlain(question.prompt),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyLarge?.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: untitled
                                        ? scheme.onSurfaceVariant
                                        : null,
                                    fontStyle: untitled
                                        ? FontStyle.italic
                                        : null,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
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
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                                if (holder != null)
                                  _RowNote(
                                    icon: Icons.lock_outline,
                                    text: context.tr('{0} bearbeitet gerade', [
                                      holder,
                                    ]),
                                    color: QuizmoColors.of(context).warning,
                                  ),
                                if (problem != null)
                                  _RowNote(
                                    icon: Icons.error_outline,
                                    text: problem,
                                    color: scheme.error,
                                  ),
                              ],
                            ),
                          ),
                          // The text takes the whole width, also on phones;
                          // the actions sit in one menu next to the drag
                          // handle (#12: the menu moves without dragging).
                          ReorderableDragStartListener(
                            index: index,
                            child: MouseRegion(
                              cursor: SystemMouseCursors.grab,
                              child: SizedBox(
                                width: 40,
                                height: 44,
                                child: Icon(
                                  Icons.drag_handle,
                                  color: scheme.outline,
                                ),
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
                              // Deleting stands apart from the rest.
                              const PopupMenuDivider(),
                              PopupMenuItem(
                                value: 'delete',
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.delete_outline,
                                      size: 20,
                                      color: scheme.error,
                                    ),
                                    const SizedBox(width: QuizmoSpace.sm),
                                    Text(
                                      context.tr("Delete question"),
                                      style: TextStyle(color: scheme.error),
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
                );
              },
            ),
        ],
      ),
    );
  }
}

/// How many there are, next to a panel title.
class _CountBadge extends StatelessWidget {
  const _CountBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(QuizmoRadius.pill),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: QuizmoSpace.sm,
          vertical: 2,
        ),
        child: Text(
          '$count',
          style: theme.textTheme.labelMedium?.copyWith(
            color: scheme.onSurfaceVariant,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

/// A remark under a question of the list: an icon and its words, so the
/// colour is never the only signal.
class _RowNote extends StatelessWidget {
  const _RowNote({required this.icon, required this.text, required this.color});

  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: QuizmoSpace.xs),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 14, color: color),
        ),
        const SizedBox(width: QuizmoSpace.xs),
        Expanded(
          child: Text(
            text,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: color),
          ),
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
          const SizedBox(height: QuizmoSpace.lg),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              context.tr('Teamfarbe'),
              style: Theme.of(context).textTheme.labelLarge,
            ),
          ),
          const SizedBox(height: QuizmoSpace.sm),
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
