import 'package:material_ui/material_ui.dart';

import '../../../core/models/models.dart';
import '../../common/quizmo_theme.dart';
import '../../l10n/app_localizations.dart';
import 'selection_dropdown.dart';

enum _PenaltyKind { perQuestion, questionShare, fixed, totalShare }

/// Chooses what a wrong answer costs: the kind and its value.
///
/// Without a [penalty] the questions decide; on a board ([onBoard]) that is
/// the whole points of the row.
class WrongPenaltyField extends StatelessWidget {
  const WrongPenaltyField({
    required this.penalty,
    required this.onChanged,
    this.onBoard = false,
    super.key,
  });

  final WrongPenalty? penalty;
  final ValueChanged<WrongPenalty?> onChanged;
  final bool onBoard;

  @override
  Widget build(BuildContext context) {
    final shown = penalty ?? (onBoard ? const QuestionSharePenalty(100) : null);
    final (kind, value) = switch (shown) {
      null => (_PenaltyKind.perQuestion, null),
      QuestionSharePenalty(:final percent) => (
        _PenaltyKind.questionShare,
        percent,
      ),
      FixedPenalty(:final points) => (_PenaltyKind.fixed, points),
      TotalSharePenalty(:final percent) => (_PenaltyKind.totalShare, percent),
    };
    final labels = {
      if (!onBoard)
        _PenaltyKind.perQuestion: context.tr('Wie bei jeder Frage eingestellt'),
      _PenaltyKind.questionShare: context.tr('Prozent der Fragepunkte'),
      _PenaltyKind.fixed: context.tr('Fester Wert'),
      _PenaltyKind.totalShare: context.tr('Prozent der eigenen Gesamtpunkte'),
    };
    final explanation = switch (kind) {
      _PenaltyKind.perQuestion => context.tr(
        'Jede Frage hat ihren eigenen Abzug, du stellst ihn bei der Frage ein.',
      ),
      _PenaltyKind.questionShare => context.tr(
        'Eine falsche Antwort kostet diesen Anteil der Punkte, die es für die richtige gegeben hätte.',
      ),
      _PenaltyKind.fixed => context.tr(
        'Eine falsche Antwort kostet immer gleich viele Punkte.',
      ),
      _PenaltyKind.totalShare => context.tr(
        'Eine falsche Antwort kostet diesen Anteil der Punkte, die das Team (ohne Teams: der Spieler) gerade hat. Wer keine Punkte hat, verliert nichts.',
      ),
    };
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SelectionDropdown<_PenaltyKind>(
          key: const ValueKey('wrong-penalty-kind'),
          label: context.tr('Punktabzug bei falschen Antworten'),
          value: kind,
          items: [
            for (final entry in labels.entries)
              DropdownMenuItem(value: entry.key, child: Text(entry.value)),
          ],
          onChanged: (next) {
            if (next == null || next == kind) return;
            onChanged(switch (next) {
              _PenaltyKind.perQuestion => null,
              _PenaltyKind.questionShare => const QuestionSharePenalty(100),
              _PenaltyKind.fixed => const FixedPenalty(10),
              _PenaltyKind.totalShare => const TotalSharePenalty(10),
            });
          },
        ),
        if (value != null) ...[
          const SizedBox(height: QuizmoSpace.md),
          TextFormField(
            // A new kind starts with its own value.
            key: ValueKey('wrong-penalty-${kind.name}'),
            initialValue: '$value',
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: kind == _PenaltyKind.fixed
                  ? context.tr('Abzug in Punkten (1–1000000)')
                  : context.tr('Abzug in Prozent (1–100)'),
            ),
            onChanged: (text) {
              final number = int.tryParse(text.trim()) ?? 0;
              onChanged(switch (kind) {
                _PenaltyKind.perQuestion => null,
                _PenaltyKind.questionShare => QuestionSharePenalty(number),
                _PenaltyKind.fixed => FixedPenalty(number),
                _PenaltyKind.totalShare => TotalSharePenalty(number),
              });
            },
          ),
        ],
        const SizedBox(height: QuizmoSpace.sm),
        Text(
          explanation,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
