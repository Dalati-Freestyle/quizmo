/// Editor panel for the Jeopardy board of a quiz.
///
/// Every cell holds an ordinary [Question] of *any* kind: tapping a cell opens
/// the regular question editor, and the list of kinds offered for a new cell
/// is [kQuestionTemplates] — so a new question type (or one with audio or video
/// attached) becomes available on the board as soon as it has a template.
library;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';

import '../../../core/models/models.dart';
import '../../common/adaptive_layout.dart';
import '../../common/quizmo_theme.dart';
import 'question_editor.dart';
import 'quiz_editor_cubit.dart';
import '../pool/question_pool_page.dart';
import 'selection_dropdown.dart';
import 'wrong_penalty_field.dart';

const double _kRowLabelWidth = 92;
const double _kCellWidth = 172;
const double _kCellHeight = 84;
const double _kHeaderHeight = 56;
const double _kGap = 8;

/// Lets the host lay out the board and fill its cells.
class JeopardyBoardEditorPanel extends StatelessWidget {
  /// Creates the panel for [board] of [quiz], editing through [cubit].
  const JeopardyBoardEditorPanel({
    required this.quiz,
    required this.board,
    required this.cubit,
    required this.createId,
    super.key,
  });

  /// The quiz being edited; provides the questions the cells point to.
  final Quiz quiz;

  /// The board of [quiz].
  final JeopardyBoard board;

  /// Receives every edit.
  final QuizEditorCubit cubit;

  /// Generates ids for new questions.
  final String Function() createId;

  @override
  Widget build(BuildContext context) {
    final questions = {
      for (final question in quiz.questions) question.id: question,
    };

    return PanelCard(
      title: context.tr("Jeopardy board"),
      icon: Icons.grid_view,
      trailing: Wrap(
        children: [
          IconButton(
            tooltip: context.tr("Add category (column)"),
            onPressed: cubit.addCategory,
            icon: const Icon(Icons.view_column_outlined),
          ),
          IconButton(
            tooltip: context.tr("Add point level (row)"),
            onPressed: cubit.addRow,
            icon: const Icon(Icons.table_rows_outlined),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            value: board.penalizeWrongAnswers,
            onChanged: (value) =>
                cubit.updateBoardRules(penalizeWrongAnswers: value),
            title: Text(context.tr("Wrong answers cost points")),
            subtitle: Text(
              context.tr(
                "Wie viel, stellst du darunter ein. Ein Daily Double kostet immer den Einsatz.",
              ),
            ),
          ),
          if (board.penalizeWrongAnswers) ...[
            const SizedBox(height: 8),
            WrongPenaltyField(
              penalty: board.wrongPenalty,
              onBoard: true,
              onChanged: cubit.setWrongPenalty,
            ),
            const SizedBox(height: 8),
          ],
          const SizedBox(height: 8),
          SelectionDropdown<BoardAnswerers>(
            key: const ValueKey('board-answerers'),
            label: context.tr("Wer darf antworten?"),
            value: board.answerers,
            items: [
              for (final answerers in BoardAnswerers.values)
                DropdownMenuItem(
                  value: answerers,
                  child: Text(switch (answerers) {
                    BoardAnswerers.pickingTeam => context.tr(
                      "Nur das Team am Zug",
                    ),
                    BoardAnswerers.buzzerForAll => context.tr(
                      "Alle, aber nur bei Buzzer-Fragen",
                    ),
                    BoardAnswerers.everybody => context.tr(
                      "Alle, bei jeder Frage",
                    ),
                  }),
                ),
            ],
            onChanged: (value) => cubit.updateBoardRules(answerers: value),
          ),
          const SizedBox(height: 4),
          Text(
            context.tr(
              "Das Team am Zug wählt immer die Frage aus. Beim Daily Double antwortet nur dieses Team.",
            ),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          if (board.answerers != BoardAnswerers.everybody)
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              value: board.allowSteal,
              onChanged: (value) => cubit.updateBoardRules(allowSteal: value),
              title: Text(context.tr("Other teams may steal")),
              subtitle: Text(
                context.tr(
                  "The picking team answers first; after a miss the other teams may answer. Off: the question ends after the first miss.",
                ),
              ),
            ),
          const SizedBox(height: 8),
          Text(
            context.tr(
              "The points of a cell come from its row; the scoring rule of the question itself is ignored on the board. Tap a category or a row label to rename it, a cell to edit its question, the star to make it a Daily Double.",
            ),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            context.tr(
              "Drag a question by its handle (or long-press it) onto another cell to swap the two, or onto an empty cell to move it. A Daily Double moves with its question.",
            ),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          _HorizontalBoardScroller(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const SizedBox(width: _kRowLabelWidth + _kGap),
                    for (var c = 0; c < board.categories.length; c++) ...[
                      _CategoryHeader(
                        name: board.categories[c].name,
                        onTap: () => _editCategory(context, c),
                      ),
                      const SizedBox(width: _kGap),
                    ],
                  ],
                ),
                const SizedBox(height: _kGap),
                for (var r = 0; r < board.rowCount; r++) ...[
                  Row(
                    children: [
                      _RowLabel(
                        points: board.rowPoints[r],
                        onTap: () => _editRow(context, r),
                      ),
                      const SizedBox(width: _kGap),
                      for (var c = 0; c < board.categories.length; c++) ...[
                        _MovableCell(
                          position: (category: c, row: r),
                          onMove: (from) => cubit.moveCell(
                            fromCategory: from.category,
                            fromRow: from.row,
                            toCategory: c,
                            toRow: r,
                          ),
                          cell: board.cellAt(c, r),
                          question: questions[board.cellAt(c, r).questionId],
                          onTap: () => _editCell(context, c, r),
                          onToggleDailyDouble: () =>
                              cubit.toggleDailyDouble(c, r),
                          onClear: () => cubit.clearCell(c, r),
                        ),
                        const SizedBox(width: _kGap),
                      ],
                    ],
                  ),
                  const SizedBox(height: _kGap),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _editCategory(BuildContext context, int index) async {
    final result = await showDialog<_EditResult>(
      context: context,
      builder: (_) => _EditDialog(
        title: context.tr("Category"),
        label: context.tr("Category name"),
        initialValue: board.categories[index].name,
        deleteLabel: board.categories.length > 1
            ? context.tr("Delete category and its questions")
            : null,
      ),
    );
    if (result == null) return;
    if (result.delete) {
      cubit.removeCategory(index);
    } else {
      cubit.renameCategory(index, result.value);
    }
  }

  Future<void> _editRow(BuildContext context, int row) async {
    final result = await showDialog<_EditResult>(
      context: context,
      builder: (_) => _EditDialog(
        title: context.tr("Row {0}", [row + 1]),
        label: context.tr("Points of this row"),
        initialValue: '${board.rowPoints[row]}',
        isNumber: true,
        deleteLabel: board.rowCount > 1
            ? context.tr("Delete row and its questions")
            : null,
      ),
    );
    if (result == null) return;
    if (result.delete) {
      cubit.removeRow(row);
    } else if (int.tryParse(result.value) case final points? when points > 0) {
      cubit.setRowPoints(row, points);
    }
  }

  Future<void> _editCell(BuildContext context, int category, int row) async {
    final cell = board.cellAt(category, row);
    Question? question;
    for (final candidate in quiz.questions) {
      if (candidate.id == cell.questionId) question = candidate;
    }

    final existing = question != null;
    question ??= await _chooseNewQuestion(context);
    if (question == null || !context.mounted) return;
    // In a shared session only one person edits a question at a time (#93).
    if (existing) {
      final holder = await cubit.beginQuestionEdit(question.id);
      if (holder != null) {
        if (context.mounted) {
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
    if (!context.mounted) return;
    final Question? edited;
    try {
      edited = await Navigator.of(context).push<Question>(
        MaterialPageRoute<Question>(
          builder: (_) => QuestionEditorPage(
            question: question!,
            format: quiz.format,
            categories: quiz.categories,
          ),
        ),
      );
    } finally {
      if (existing) cubit.endQuestionEdit(question.id);
    }
    if (edited == null) return;
    cubit.saveCellQuestion(category: category, row: row, question: edited);
  }

  Future<Question?> _chooseNewQuestion(BuildContext context) async {
    QuestionTemplate? selected;
    final template = await showDialog<QuestionTemplate>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: Text(context.tr("Add question")),
          content: SizedBox(
            width: 360,
            child: QuestionTemplateDropdown(
              value: selected,
              onChanged: (value) => setState(() => selected = value),
            ),
          ),
          actions: [
            // Every pool question fits every cell (#4).
            TextButton.icon(
              key: const ValueKey('cell-from-pool'),
              onPressed: () => Navigator.of(dialogContext).pop(_fromPool),
              icon: const Icon(Icons.inventory_2_outlined),
              label: Text(context.tr("Aus dem Fragenpool")),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(context.tr("Cancel")),
            ),
            FilledButton(
              onPressed: selected == null
                  ? null
                  : () => Navigator.of(dialogContext).pop(selected),
              child: Text(context.tr("Add question")),
            ),
          ],
        ),
      ),
    );
    if (identical(template, _fromPool)) {
      if (!context.mounted) return null;
      final chosen = await pickFromQuestionPool(context);
      if (chosen.isEmpty) return null;
      // One question per cell: the first chosen one.
      return QuestionPool.copiesForQuiz(chosen.take(1), {
        for (final question in quiz.questions) question.id,
      }, createId: createId).single;
    }
    return template?.create(createId());
  }

  /// Marks the choice "from the question pool" in the template dialog.
  static final _fromPool = QuestionTemplate(
    label: 'pool',
    icon: Icons.inventory_2_outlined,
    create: (id) => throw UnsupportedError('Picked from the pool'),
  );
}

/// Scrolls a board that is wider than the panel sideways.
///
/// Desktop mice usually have no horizontal wheel, so the scrollbar stays
/// visible and the board can also be dragged with the mouse (or scrolled with
/// Shift + wheel).
class _HorizontalBoardScroller extends StatefulWidget {
  const _HorizontalBoardScroller({required this.child});

  final Widget child;

  @override
  State<_HorizontalBoardScroller> createState() =>
      _HorizontalBoardScrollerState();
}

class _HorizontalBoardScrollerState extends State<_HorizontalBoardScroller> {
  final ScrollController _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final behavior = ScrollConfiguration.of(context).copyWith(
      scrollbars: false,
      dragDevices: {
        ...ScrollConfiguration.of(context).dragDevices,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
      },
    );
    return Scrollbar(
      controller: _controller,
      thumbVisibility: true,
      child: ScrollConfiguration(
        behavior: behavior,
        child: SingleChildScrollView(
          controller: _controller,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.only(bottom: 14),
          child: widget.child,
        ),
      ),
    );
  }
}

class _CategoryHeader extends StatelessWidget {
  const _CategoryHeader({required this.name, required this.onTap});

  final String name;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: _kCellWidth,
      height: _kHeaderHeight,
      child: Material(
        color: scheme.primary,
        borderRadius: BorderRadius.circular(QuizmoRadius.md),
        child: InkWell(
          borderRadius: BorderRadius.circular(QuizmoRadius.md),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    name.trim().isEmpty ? context.tr("Unnamed") : name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: scheme.onPrimary,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Icon(Icons.edit_outlined, size: 14, color: scheme.onPrimary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RowLabel extends StatelessWidget {
  const _RowLabel({required this.points, required this.onTap});

  final int points;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: _kRowLabelWidth,
      height: _kCellHeight,
      child: Material(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(QuizmoRadius.md),
        child: InkWell(
          borderRadius: BorderRadius.circular(QuizmoRadius.md),
          onTap: onTap,
          child: Center(
            child: Text(
              '$points',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: scheme.onSecondaryContainer,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Position of a cell on the board; the payload of a cell drag.
typedef _CellPosition = ({int category, int row});

/// A board cell that can be dragged onto another cell and accepts drops.
///
/// An occupied cell starts a drag from its handle (immediately, also with a
/// mouse) or from anywhere after a long press (touch screens, where a plain
/// drag scrolls the board). Every cell is a drop target: an occupied target
/// swaps the two questions, an empty one receives the question.
class _MovableCell extends StatelessWidget {
  const _MovableCell({
    required this.position,
    required this.onMove,
    required this.cell,
    required this.question,
    required this.onTap,
    required this.onToggleDailyDouble,
    required this.onClear,
  });

  final _CellPosition position;
  final void Function(_CellPosition from) onMove;
  final JeopardyCell cell;
  final Question? question;
  final VoidCallback onTap;
  final VoidCallback onToggleDailyDouble;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    Widget tile({Widget? dragHandle}) => _CellTile(
      cell: cell,
      question: question,
      onTap: onTap,
      onToggleDailyDouble: onToggleDailyDouble,
      onClear: onClear,
      dragHandle: dragHandle,
    );

    final feedback = Material(
      color: Colors.transparent,
      elevation: 6,
      borderRadius: BorderRadius.circular(QuizmoRadius.md),
      child: Opacity(
        opacity: 0.85,
        child: _CellTile(
          cell: cell,
          question: question,
          onTap: null,
          onToggleDailyDouble: null,
          onClear: null,
        ),
      ),
    );
    final placeholder = Opacity(opacity: 0.35, child: tile());

    return DragTarget<_CellPosition>(
      onWillAcceptWithDetails: (details) => details.data != position,
      onAcceptWithDetails: (details) => onMove(details.data),
      builder: (context, candidates, _) {
        final content = question == null
            ? tile()
            : LongPressDraggable<_CellPosition>(
                data: position,
                feedback: feedback,
                childWhenDragging: placeholder,
                child: tile(
                  dragHandle: Draggable<_CellPosition>(
                    data: position,
                    feedback: feedback,
                    child: Tooltip(
                      message: context.tr("Drag to swap or move"),
                      child: MouseRegion(
                        cursor: SystemMouseCursors.grab,
                        child: Padding(
                          padding: const EdgeInsets.all(4),
                          child: Icon(
                            Icons.drag_indicator,
                            size: 18,
                            color: scheme.outline,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
        return DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(QuizmoRadius.md),
            border: candidates.isNotEmpty
                ? Border.all(color: scheme.primary, width: 3)
                : null,
          ),
          child: content,
        );
      },
    );
  }
}

class _CellTile extends StatelessWidget {
  const _CellTile({
    required this.cell,
    required this.question,
    required this.onTap,
    required this.onToggleDailyDouble,
    required this.onClear,
    this.dragHandle,
  });

  final JeopardyCell cell;
  final Question? question;
  final VoidCallback? onTap;
  final VoidCallback? onToggleDailyDouble;
  final VoidCallback? onClear;

  /// Starts dragging the question to another cell; shown on occupied cells.
  final Widget? dragHandle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final current = question;

    return SizedBox(
      width: _kCellWidth,
      height: _kCellHeight,
      child: Material(
        color: current == null
            ? scheme.surfaceContainerHighest.withValues(alpha: 0.4)
            : scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(QuizmoRadius.md),
        child: InkWell(
          borderRadius: BorderRadius.circular(QuizmoRadius.md),
          onTap: onTap,
          child: current == null
              ? Center(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.add, size: 18, color: scheme.outline),
                      const SizedBox(width: 4),
                      Text(
                        context.tr("Add question"),
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: scheme.outline,
                        ),
                      ),
                    ],
                  ),
                )
              : Padding(
                  padding: const EdgeInsets.fromLTRB(10, 6, 2, 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Text(
                                current.prompt.isEmpty
                                    ? context.tr("Untitled question")
                                    : markdownToPlain(current.prompt),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                            ?dragHandle,
                          ],
                        ),
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              context.tr(current.kindLabel),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: scheme.outline,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: cell.isDailyDouble
                                ? context.tr("Remove Daily Double")
                                : context.tr("Make Daily Double"),
                            visualDensity: VisualDensity.compact,
                            iconSize: 18,
                            onPressed: onToggleDailyDouble,
                            icon: Icon(
                              cell.isDailyDouble
                                  ? Icons.star
                                  : Icons.star_border,
                              color: cell.isDailyDouble
                                  ? scheme.tertiary
                                  : null,
                            ),
                          ),
                          IconButton(
                            tooltip: context.tr("Remove question"),
                            visualDensity: VisualDensity.compact,
                            iconSize: 18,
                            onPressed: onClear,
                            icon: const Icon(Icons.delete_outline),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

final class _EditResult {
  const _EditResult(this.value, {this.delete = false});

  final String value;
  final bool delete;
}

class _EditDialog extends StatefulWidget {
  const _EditDialog({
    required this.title,
    required this.label,
    required this.initialValue,
    this.isNumber = false,
    this.deleteLabel,
  });

  final String title;
  final String label;
  final String initialValue;
  final bool isNumber;
  final String? deleteLabel;

  @override
  State<_EditDialog> createState() => _EditDialogState();
}

class _EditDialogState extends State<_EditDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialValue,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final value = _controller.text.trim();
    if (value.isEmpty) return;
    if (widget.isNumber && (int.tryParse(value) ?? 0) <= 0) return;
    Navigator.of(context).pop(_EditResult(value));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _controller,
      autofocus: true,
      keyboardType: widget.isNumber ? TextInputType.number : null,
      decoration: InputDecoration(labelText: widget.label),
      onSubmitted: (_) => _save(),
    ),
    actions: [
      if (widget.deleteLabel case final label?)
        TextButton(
          onPressed: () =>
              Navigator.of(context).pop(const _EditResult('', delete: true)),
          child: Text(label),
        ),
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(context.tr("Cancel")),
      ),
      FilledButton(onPressed: _save, child: Text(context.tr("Save"))),
    ],
  );
}
