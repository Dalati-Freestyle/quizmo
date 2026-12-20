/// Leaderboard and solutions of a finished self-paced run (#113), for the
/// players (after the deadline) and the owner.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../../core/net/self_paced_client.dart';
import '../common/question_result_view.dart';
import '../common/quiz_markdown.dart';
import '../common/quizmo_theme.dart';
import '../common/revealed_solution.dart';
import '../l10n/app_localizations.dart';

const _figures = [FontFeature.tabularFigures()];

class SelfPacedResultsView extends StatelessWidget {
  const SelfPacedResultsView({required this.results, this.ownName, super.key});

  final SelfPacedResults results;

  /// The name this device played with; its entry and answers are marked.
  /// `null` for the owner and when the device does not know it any more.
  final String? ownName;

  bool _isOwn(String name) => ownName != null && name == ownName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListView(
      padding: const EdgeInsets.all(QuizmoSpace.lg),
      children: [
        Text(context.tr('Rangliste'), style: theme.textTheme.headlineSmall),
        const SizedBox(height: QuizmoSpace.md),
        if (results.leaderboard.isEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(QuizmoSpace.xl),
              child: Row(
                children: [
                  Icon(
                    Icons.group_off_outlined,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: QuizmoSpace.md),
                  Expanded(
                    child: Text(
                      context.tr('Niemand hat teilgenommen.'),
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          )
        else
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (index, entry) in results.leaderboard.indexed) ...[
                  if (index > 0) const Divider(),
                  _RankingRow(
                    rank: index + 1,
                    entry: entry,
                    own: _isOwn(entry.name),
                  ),
                ],
              ],
            ),
          ),
        const SizedBox(height: QuizmoSpace.xxl),
        Text(context.tr('Lösungen'), style: theme.textTheme.headlineSmall),
        for (final (index, result) in results.questions.indexed)
          Card(
            margin: const EdgeInsets.only(top: QuizmoSpace.md),
            child: Padding(
              padding: const EdgeInsets.all(QuizmoSpace.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    context.tr('Frage {0}', ['${index + 1}']),
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontFeatures: _figures,
                    ),
                  ),
                  const SizedBox(height: QuizmoSpace.xs),
                  QuizMarkdown(
                    result.question.prompt,
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: QuizmoSpace.md),
                  RevealedSolution(
                    label: result.question is TrueFalseQuestion
                        ? context.tr(result.question.solutionLabel)
                        : result.question.solutionLabel,
                    fontSize: 16,
                  ),
                  if (result.answers.isNotEmpty)
                    const SizedBox(height: QuizmoSpace.sm),
                  for (final answer in result.answers)
                    _AnswerRow(
                      answer: answer,
                      question: result.question,
                      own: _isOwn(answer.name),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// One place of the leaderboard: rank, name, what it is made of, points.
class _RankingRow extends StatelessWidget {
  const _RankingRow({
    required this.rank,
    required this.entry,
    required this.own,
  });

  final int rank;
  final SelfPacedRanking entry;
  final bool own;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final leader = rank == 1;
    return Container(
      // The own row: a bar at the edge, a fill and the word, not colour alone.
      decoration: BoxDecoration(
        color: own ? scheme.surfaceContainerHigh : null,
        border: own
            ? Border(left: BorderSide(color: scheme.primary, width: 4))
            : null,
      ),
      padding: EdgeInsets.fromLTRB(
        own ? QuizmoSpace.md : QuizmoSpace.lg,
        QuizmoSpace.md,
        QuizmoSpace.lg,
        QuizmoSpace.md,
      ),
      child: Row(
        children: [
          // The leader carries the amber of the stage.
          Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: leader ? scheme.tertiary : scheme.surfaceContainerHighest,
              shape: BoxShape.circle,
            ),
            child: Text(
              '$rank',
              style: theme.textTheme.titleMedium?.copyWith(
                color: leader ? scheme.onTertiary : scheme.onSurfaceVariant,
                fontWeight: FontWeight.w700,
                fontFeatures: _figures,
              ),
            ),
          ),
          const SizedBox(width: QuizmoSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        entry.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: leader || own
                              ? FontWeight.w700
                              : FontWeight.w600,
                        ),
                      ),
                    ),
                    if (own) ...[
                      const SizedBox(width: QuizmoSpace.sm),
                      const _OwnBadge(),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  context.tr('{0} richtig von {1} · {2} s', [
                    '${entry.correct}',
                    '${entry.answered}',
                    (entry.timeMs / 1000).toStringAsFixed(1),
                  ]),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontFeatures: _figures,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: QuizmoSpace.md),
          Text(
            context.tr('{0} Pkt.', ['${entry.points}']),
            style: theme.textTheme.titleLarge?.copyWith(
              fontSize: leader ? 24 : 20,
              color: leader ? scheme.tertiary : null,
              fontFeatures: _figures,
            ),
          ),
        ],
      ),
    );
  }
}

/// "Du" next to the own name.
class _OwnBadge extends StatelessWidget {
  const _OwnBadge();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: QuizmoSpace.sm,
        vertical: 2,
      ),
      decoration: BoxDecoration(
        color: scheme.primaryContainer,
        borderRadius: BorderRadius.circular(QuizmoRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.person, size: 14, color: scheme.onPrimaryContainer),
          const SizedBox(width: QuizmoSpace.xs),
          Text(
            context.tr('Du'),
            style: theme.textTheme.labelMedium?.copyWith(
              color: scheme.onPrimaryContainer,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

/// What one participant answered: verdict (icon and colour), answer, points.
class _AnswerRow extends StatelessWidget {
  const _AnswerRow({
    required this.answer,
    required this.question,
    required this.own,
  });

  final ({String name, int points, double accuracy, AnswerSubmission? answer})
  answer;
  final Question question;
  final bool own;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = QuizmoColors.of(context);
    final right = answer.accuracy >= 1;
    final partly = !right && answer.accuracy > 0;
    final weight = own ? FontWeight.w700 : null;
    return Padding(
      padding: const EdgeInsets.only(top: QuizmoSpace.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            right
                ? Icons.check_circle_outline
                : partly
                ? Icons.adjust
                : Icons.cancel_outlined,
            size: 20,
            color: right
                ? colors.success
                : partly
                ? colors.warning
                : scheme.error,
            semanticLabel: right
                ? context.tr('richtig')
                : partly
                ? context.tr('teilweise richtig')
                : context.tr('falsch'),
          ),
          const SizedBox(width: QuizmoSpace.sm),
          Expanded(
            child: Text(
              '${answer.name}: ${answer.answer == null ? context.tr('keine Antwort') : answerLabel(answer.answer!, question, context: context)}',
              style: TextStyle(fontWeight: weight),
            ),
          ),
          const SizedBox(width: QuizmoSpace.sm),
          Text(
            '${answer.points}',
            style: TextStyle(fontWeight: weight, fontFeatures: _figures),
          ),
        ],
      ),
    );
  }
}
