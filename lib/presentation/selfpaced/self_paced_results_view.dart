/// Leaderboard and solutions of a finished self-paced run (#113), for the
/// players (after the deadline) and the owner.
library;

import 'package:flutter/material.dart';

import '../../core/models/models.dart';
import '../../core/net/self_paced_client.dart';
import '../common/question_result_view.dart';
import '../common/quiz_markdown.dart';
import '../common/revealed_solution.dart';
import '../l10n/app_localizations.dart';

class SelfPacedResultsView extends StatelessWidget {
  const SelfPacedResultsView({required this.results, super.key});

  final SelfPacedResults results;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(context.tr('Rangliste'), style: theme.textTheme.titleLarge),
        const SizedBox(height: 8),
        if (results.leaderboard.isEmpty)
          Text(context.tr('Niemand hat teilgenommen.')),
        for (final (index, entry) in results.leaderboard.indexed)
          ListTile(
            leading: CircleAvatar(child: Text('${index + 1}')),
            title: Text(entry.name),
            subtitle: Text(
              context.tr('{0} richtig von {1} · {2} s', [
                '${entry.correct}',
                '${entry.answered}',
                (entry.timeMs / 1000).toStringAsFixed(1),
              ]),
            ),
            trailing: Text(
              context.tr('{0} Pkt.', ['${entry.points}']),
              style: theme.textTheme.titleMedium,
            ),
          ),
        const SizedBox(height: 24),
        Text(context.tr('Lösungen'), style: theme.textTheme.titleLarge),
        for (final (index, result) in results.questions.indexed)
          Card(
            margin: const EdgeInsets.only(top: 12),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    context.tr('Frage {0}', ['${index + 1}']),
                    style: theme.textTheme.labelLarge,
                  ),
                  QuizMarkdown(
                    result.question.prompt,
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  RevealedSolution(
                    label: result.question is TrueFalseQuestion
                        ? context.tr(result.question.solutionLabel)
                        : result.question.solutionLabel,
                    fontSize: 16,
                  ),
                  for (final answer in result.answers)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Row(
                        children: [
                          Icon(
                            answer.accuracy >= 1
                                ? Icons.check_circle_outline
                                : answer.accuracy > 0
                                ? Icons.adjust
                                : Icons.cancel_outlined,
                            size: 18,
                            semanticLabel: answer.accuracy >= 1
                                ? context.tr('richtig')
                                : answer.accuracy > 0
                                ? context.tr('teilweise richtig')
                                : context.tr('falsch'),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${answer.name}: ${answer.answer == null ? context.tr('keine Antwort') : answerLabel(answer.answer!, result.question, context: context)}',
                            ),
                          ),
                          Text('${answer.points}'),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
