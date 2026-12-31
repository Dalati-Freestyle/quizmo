/// Player renderer for `MultipleChoiceQuestion`.
library;

import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';

import '../../../core/models/models.dart';
import 'new_question_views.dart';
import '../../common/quiz_markdown.dart';
import '../../common/quizmo_theme.dart';
import '../../common/stage_beside.dart';

/// Shows the prompt and the selectable options.
///
/// After the round is revealed the widget switches into a result mode that
/// marks the correct option and the player's own pick.
class MultipleChoiceQuestionView extends StatefulWidget {
  /// Creates the view.
  const MultipleChoiceQuestionView({
    required this.question,
    required this.status,
    required this.selectedOptionId,
    required this.onSelect,
    this.selectedOptionIds = const [],
    this.onSubmitMultiple,
    this.enabled = true,
    this.submissionAccepted = false,
    this.team,
    this.onChanged,
    super.key,
  });

  /// The question on stage, redacted until the reveal.
  final MultipleChoiceQuestion question;

  /// Lifecycle of the round.
  final RoundStatus status;

  /// Option this client already submitted, if any.
  final String? selectedOptionId;

  /// Invoked with the chosen option id.
  final ValueChanged<String> onSelect;

  final List<String> selectedOptionIds;
  final ValueChanged<List<String>>? onSubmitMultiple;
  final bool enabled;
  final bool submissionAccepted;

  /// Set when the team shares one answer.
  final TeamAnswerMode? team;

  /// Called with every change of a multiple selection, before it is sent.
  final ValueChanged<List<String>>? onChanged;
  @override
  State<MultipleChoiceQuestionView> createState() =>
      _MultipleChoiceQuestionViewState();
}

class _MultipleChoiceQuestionViewState extends State<MultipleChoiceQuestionView>
    with SingleTickerProviderStateMixin {
  final Set<String> draft = {};
  bool submitted = false;

  /// The beat between the reveal and the right option lighting up. Only a
  /// reveal seen on this page gets one, and none with reduced motion.
  late final AnimationController _drumroll = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 600),
  )..addStatusListener((_) => setState(() {}));

  @override
  void dispose() {
    _drumroll.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant MultipleChoiceQuestionView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.status != RoundStatus.revealed &&
        widget.status == RoundStatus.revealed &&
        !QuizmoMotion.reduced(context)) {
      _drumroll.forward(from: 0);
    }
    if (oldWidget.selectedOptionId != null && widget.selectedOptionId == null) {
      submitted = false;
    }
  }

  MultipleChoiceQuestion get question => widget.question;
  RoundStatus get status => widget.status;
  String? get selectedOptionId => widget.selectedOptionId;
  Set<String> get selected => widget.team != null && draft.isNotEmpty
      ? draft
      : widget.selectedOptionIds.isNotEmpty
      ? widget.selectedOptionIds.toSet()
      : {
          if (selectedOptionId != null && selectedOptionId != 'submitted')
            selectedOptionId!,
          ...draft,
        };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final team = widget.team;
    final isLocked =
        !widget.enabled ||
        !status.acceptsInput ||
        (team == null && (selectedOptionId != null || submitted));
    final counts = switch (team?.valid) {
      MultipleChoiceAnswer(:final selectedOptionIds) =>
        selectedOptionIds.toSet(),
      _ => const <String>{},
    };
    final sentMultiple =
        team != null &&
        counts.isNotEmpty &&
        counts.length == selected.length &&
        counts.containsAll(selected);

    // The card below the options already says when the host has the answer.
    final statusLine = switch (status) {
      RoundStatus.revealed when !_drumroll.isAnimating =>
        isPermutation(selected.toList(), question.solutionOptionIds)
            ? context.tr("Richtig!")
            : context.tr("Not this time."),
      _ when selectedOptionId != null || submitted =>
        widget.submissionAccepted
            ? null
            : context.tr('Sending. Waiting for host confirmation...'),
      _ =>
        question.allowMultipleAnswers
            ? context.tr("Wähle alle richtigen Antworten und logge sie ein.")
            : context.tr(
                team == null
                    ? 'Ein Druck loggt deine Antwort verbindlich ein.'
                    : 'Ein Druck sendet die Antwort für dein Team.',
              ),
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The question leads; the options follow right below it.
        if (!StageBeside.of(context)) ...[
          QuizMarkdown(question.prompt, style: promptStyle(context, question)),
          const SizedBox(height: QuizmoSpace.lg),
        ],
        for (final option in question.options) ...[
          _OptionTile(
            multiple: question.allowMultipleAnswers,
            option: option,
            isSelected: selected.contains(option.id),
            // The right option lights up after the drumroll of the reveal.
            isCorrect: !question.hasSolution || _drumroll.isAnimating
                ? null
                : question.isCorrect(option.id),
            enabled: !isLocked,
            note: counts.contains(option.id) ? context.tr('Teamantwort') : null,
            onTap: () {
              if (isLocked ||
                  (team == null &&
                      (submitted || widget.selectedOptionId != null))) {
                return;
              }
              // The own last choice is where editing goes on after a reload.
              if (team != null && draft.isEmpty) {
                draft.addAll(widget.selectedOptionIds);
              }
              setState(() {
                if (question.allowMultipleAnswers) {
                  if (!draft.add(option.id)) draft.remove(option.id);
                } else {
                  if (team != null) draft.clear();
                  draft.add(option.id);
                  submitted = true;
                }
              });
              if (question.allowMultipleAnswers) {
                widget.onChanged?.call(draft.toList());
              } else {
                widget.onSelect(option.id);
              }
            },
          ),
          const SizedBox(height: QuizmoSpace.md),
        ],
        if (question.allowMultipleAnswers)
          FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(56),
            ),
            onPressed:
                !isLocked &&
                    draft.isNotEmpty &&
                    !sentMultiple &&
                    widget.onSubmitMultiple != null
                ? () {
                    if (team == null &&
                        (submitted || widget.selectedOptionId != null)) {
                      return;
                    }
                    setState(() => submitted = true);
                    widget.onSubmitMultiple!(draft.toList());
                  }
                : null,
            child: Text(
              context.tr(
                sentMultiple
                    ? 'Gesendet'
                    : team?.valid != null
                    ? 'Antwort ersetzen'
                    : 'Antworten einloggen',
              ),
            ),
          ),
        // Below the options: a changing line must not move them.
        if (statusLine != null)
          Padding(
            padding: const EdgeInsets.only(top: QuizmoSpace.sm),
            child: Text(
              statusLine,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
      ],
    );
  }
}

class _OptionTile extends StatelessWidget {
  const _OptionTile({
    required this.option,
    required this.isSelected,
    required this.isCorrect,
    required this.enabled,
    required this.onTap,
    this.note,
    this.multiple = false,
  });

  /// Several options may be picked: boxes instead of round marks.
  final bool multiple;

  /// Extra label, such as the mark of the answer that counts for the team.
  final String? note;

  final AnswerOption option;
  final bool isSelected;

  /// `null` while the solution is still redacted.
  final bool? isCorrect;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = QuizmoColors.of(context);
    // Every state has its own fill, outline and icon: right is green with
    // a check, the own wrong pick red with a cross, the own pick indigo
    // with a filled mark (and a lock once it cannot be changed any more).
    final (background, border, foreground, IconData icon) = switch ((
      isCorrect,
      isSelected,
    )) {
      (true, _) => (
        colors.successContainer,
        colors.success,
        colors.onSuccessContainer,
        Icons.check_circle,
      ),
      (false, true) => (
        scheme.errorContainer,
        scheme.error,
        scheme.onErrorContainer,
        Icons.cancel,
      ),
      (_, true) => (
        scheme.primaryContainer,
        scheme.primary,
        scheme.onPrimaryContainer,
        multiple ? Icons.check_box : Icons.radio_button_checked,
      ),
      _ => (
        scheme.surfaceContainer,
        scheme.outlineVariant,
        scheme.onSurface,
        multiple ? Icons.check_box_outline_blank : Icons.radio_button_unchecked,
      ),
    };
    final marked = isCorrect == true || isSelected;
    // Options that are out of the race step back, so the marked ones lead.
    final faded = !enabled && !marked;
    final lockedIn = !enabled && isSelected && isCorrect == null;
    final shape = BorderRadius.circular(QuizmoRadius.md);

    return Semantics(
      selected: isSelected,
      button: true,
      value: switch ((isCorrect, isSelected)) {
        (true, _) => context.tr('Richtig'),
        (false, true) => context.tr('Falsch'),
        _ => null,
      },
      child: AnimatedOpacity(
        opacity: faded ? 0.62 : 1,
        duration: QuizmoMotion.of(context, QuizmoMotion.base),
        child: Material(
          color: background,
          borderRadius: shape,
          child: InkWell(
            borderRadius: shape,
            onTap: enabled ? onTap : null,
            child: AnimatedContainer(
              duration: QuizmoMotion.of(context, QuizmoMotion.fast),
              constraints: const BoxConstraints(minHeight: 64),
              padding: const EdgeInsets.symmetric(
                horizontal: QuizmoSpace.lg,
                vertical: QuizmoSpace.md,
              ),
              decoration: BoxDecoration(
                borderRadius: shape,
                border: Border.all(color: border, width: marked ? 2 : 1),
              ),
              child: Row(
                children: [
                  Icon(
                    icon,
                    size: 24,
                    color: switch ((isCorrect, isSelected)) {
                      (true, _) => colors.success,
                      (false, true) => scheme.error,
                      (_, true) => scheme.primary,
                      _ => scheme.outline,
                    },
                  ),
                  const SizedBox(width: QuizmoSpace.md),
                  Expanded(
                    child: Text(
                      option.label,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontSize: 18,
                        height: 1.25,
                        fontWeight: marked ? FontWeight.w700 : FontWeight.w600,
                        color: foreground,
                      ),
                    ),
                  ),
                  if (note case final note?) ...[
                    const SizedBox(width: QuizmoSpace.md),
                    Icon(Icons.groups, size: 20, color: foreground),
                    const SizedBox(width: QuizmoSpace.xs),
                    Flexible(
                      child: Text(
                        note,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: foreground,
                        ),
                      ),
                    ),
                  ],
                  if (lockedIn) ...[
                    const SizedBox(width: QuizmoSpace.sm),
                    Icon(Icons.lock, size: 18, color: foreground),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
