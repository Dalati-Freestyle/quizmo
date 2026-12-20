/// Editor panel of a Meme-Party (#116): rounds, times, rerolls, extra texts
/// and the template sets the quiz plays.
library;

import 'package:material_ui/material_ui.dart';

import '../../../core/models/models.dart';
import '../../common/adaptive_layout.dart';
import '../../common/quizmo_theme.dart';
import '../../l10n/app_localizations.dart';
import '../../memes/meme_set_picker.dart';
import '../../memes/meme_set_shares.dart';

/// Settings and sets of a Meme-Party.
class MemeSetsEditorPanel extends StatelessWidget {
  /// Creates the panel.
  const MemeSetsEditorPanel({
    required this.format,
    required this.onChanged,
    super.key,
  });

  /// The format being edited.
  final MemeFormat format;

  /// Receives the changed format.
  final ValueChanged<MemeFormat> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fields = [
      _NumberField(
        key: const ValueKey('meme-rounds'),
        label: context.tr('Runden'),
        value: format.rounds,
        min: 1,
        max: 50,
        onChanged: (value) => onChanged(format.copyWith(rounds: value)),
      ),
      _NumberField(
        key: const ValueKey('meme-write-seconds'),
        label: context.tr('Zeit zum Beschriften (s, 0 = ohne)'),
        value: format.writeSeconds,
        min: 0,
        max: 3600,
        onChanged: (value) => onChanged(format.copyWith(writeSeconds: value)),
      ),
      _NumberField(
        key: const ValueKey('meme-vote-seconds'),
        label: context.tr('Zeit pro Bewertung (s, 0 = ohne)'),
        value: format.voteSeconds,
        min: 0,
        max: 600,
        onChanged: (value) => onChanged(format.copyWith(voteSeconds: value)),
      ),
      _NumberField(
        key: const ValueKey('meme-rerolls'),
        label: context.tr('Neu ziehen pro Runde'),
        value: format.rerolls,
        min: 0,
        max: 999,
        onChanged: (value) => onChanged(format.copyWith(rerolls: value)),
      ),
      _NumberField(
        key: const ValueKey('meme-extra-texts'),
        label: context.tr('Eigene Zusatztexte'),
        value: format.extraTexts,
        min: 0,
        max: 5,
        onChanged: (value) => onChanged(format.copyWith(extraTexts: value)),
      ),
    ];
    return PanelCard(
      key: const ValueKey('meme-sets-panel'),
      title: context.tr('Meme-Party'),
      icon: Icons.mood,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.tr(
              'Jede Person bekommt pro Runde eine zufällige Vorlage aus den Meme-Sets, beschriftet sie, danach bewertet die Gruppe jedes Meme. Gespielt wird ohne Teams.',
            ),
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.45,
            ),
          ),
          const SizedBox(height: QuizmoSpace.lg),
          // Fields of one width that fill the panel: two next to each other
          // where their labels fit, one on a phone.
          LayoutBuilder(
            builder: (context, constraints) {
              const gap = QuizmoSpace.md;
              final columns = constraints.maxWidth >= 520 ? 2 : 1;
              final width =
                  ((constraints.maxWidth - gap * (columns - 1)) / columns)
                      .floorToDouble();
              return Wrap(
                spacing: gap,
                // Room between the range under a field and the next label.
                runSpacing: QuizmoSpace.lg,
                children: [
                  for (final field in fields)
                    SizedBox(width: width, child: field),
                ],
              );
            },
          ),
          const SizedBox(height: QuizmoSpace.md),
          const Divider(),
          const SizedBox(height: QuizmoSpace.lg),
          Row(
            children: [
              Icon(
                Icons.collections_outlined,
                size: 20,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: QuizmoSpace.sm),
              Text(
                context.tr('Meme-Sets'),
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: QuizmoSpace.xs),
          MemeSetPicker(
            selected: format.sets,
            onChanged: (sets) => onChanged(format.copyWith(sets: sets)),
          ),
          if (format.sets.length > 1) ...[
            const SizedBox(height: QuizmoSpace.lg),
            MemeFormatShares(format: format, onChanged: onChanged),
          ],
        ],
      ),
    );
  }
}

class _NumberField extends StatefulWidget {
  const _NumberField({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    super.key,
  });

  final String label;
  final int value;
  final int min;
  final int max;
  final ValueChanged<int> onChanged;

  @override
  State<_NumberField> createState() => _NumberFieldState();
}

class _NumberFieldState extends State<_NumberField> {
  late final controller = TextEditingController(text: '${widget.value}');

  @override
  void didUpdateWidget(_NumberField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (int.tryParse(controller.text) != widget.value) {
      controller.text = '${widget.value}';
    }
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    keyboardType: TextInputType.number,
    decoration: InputDecoration(
      labelText: widget.label,
      helperText: '${widget.min}–${widget.max}',
    ),
    onChanged: (text) {
      final value = int.tryParse(text.trim());
      if (value != null && value >= widget.min && value <= widget.max) {
        widget.onChanged(value);
      }
    },
  );
}
