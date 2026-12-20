/// Thumbs for the questions after the quiz (#173), on the player's final
/// page: anonymous, changeable until the lobby moves on.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';

/// Every played question with a thumb up and a thumb down.
class QuestionRatingsView extends StatelessWidget {
  /// Creates the list.
  const QuestionRatingsView({
    required this.questions,
    required this.ratings,
    required this.onRate,
    super.key,
  });

  final List<ProtocolQuestion> questions;

  /// The player's own thumbs: question id → up.
  final Map<String, bool> ratings;

  /// Sends a thumb, `null` takes it back; `null` as a whole when the host is
  /// gone.
  final void Function(String questionId, bool? up)? onRate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // A question may be listed twice (a steal round); it has one thumb.
    final seen = <String>{};
    final rows = [
      for (final question in questions)
        if (seen.add(question.questionId)) question,
    ];
    return ExpansionTile(
      key: const ValueKey('rate-questions'),
      tilePadding: EdgeInsets.zero,
      title: Text(
        context.tr('Wie fandest du die Fragen?'),
        style: theme.textTheme.titleMedium,
      ),
      subtitle: Text(
        ratings.isEmpty
            ? context.tr('Anonym mit Daumen hoch oder runter.')
            : context.tr('{0} von {1} bewertet, anonym.', [
                ratings.length,
                rows.length,
              ]),
      ),
      children: [
        for (final question in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: QuizmoSpace.xs),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${question.number}. ${markdownToPlain(question.prompt)}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                for (final up in const [true, false])
                  _Thumb(
                    key: ValueKey(
                      'rate-${question.questionId}-${up ? 'up' : 'down'}',
                    ),
                    up: up,
                    selected: ratings[question.questionId] == up,
                    prompt: markdownToPlain(question.prompt),
                    onPressed: onRate == null
                        ? null
                        : () => onRate!(
                            question.questionId,
                            ratings[question.questionId] == up ? null : up,
                          ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({
    required this.up,
    required this.selected,
    required this.prompt,
    required this.onPressed,
    super.key,
  });

  final bool up;
  final bool selected;
  final String prompt;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    label: prompt,
    child: IconButton(
      tooltip: context.tr(up ? 'Gute Frage' : 'Schlechte Frage'),
      isSelected: selected,
      onPressed: onPressed,
      // Filled when chosen, not only coloured.
      icon: Icon(up ? Icons.thumb_up_outlined : Icons.thumb_down_outlined),
      selectedIcon: Icon(up ? Icons.thumb_up : Icons.thumb_down),
    ),
  );
}
