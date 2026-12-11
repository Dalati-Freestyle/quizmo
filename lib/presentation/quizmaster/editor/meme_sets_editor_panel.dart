/// Editor panel of a Meme-Party (#116): rounds, times, rerolls, extra texts
/// and the template sets the quiz plays.
library;

import 'package:flutter/material.dart';

import '../../../core/models/models.dart';
import '../../common/adaptive_layout.dart';
import '../../l10n/app_localizations.dart';

/// Settings and sets of a Meme-Party.
class MemeSetsEditorPanel extends StatelessWidget {
  /// Creates the panel.
  const MemeSetsEditorPanel({
    required this.format,
    required this.onChanged,
    this.setPicker,
    super.key,
  });

  /// The format being edited.
  final MemeFormat format;

  /// Receives the changed format.
  final ValueChanged<MemeFormat> onChanged;

  /// Builds the choice of sets from the meme library (`null` = only the list
  /// of the sets in the quiz).
  final Widget Function(BuildContext context)? setPicker;

  @override
  Widget build(BuildContext context) => PanelCard(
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
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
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
              onChanged: (value) =>
                  onChanged(format.copyWith(writeSeconds: value)),
            ),
            _NumberField(
              key: const ValueKey('meme-vote-seconds'),
              label: context.tr('Zeit pro Bewertung (s, 0 = ohne)'),
              value: format.voteSeconds,
              min: 0,
              max: 600,
              onChanged: (value) =>
                  onChanged(format.copyWith(voteSeconds: value)),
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
              onChanged: (value) =>
                  onChanged(format.copyWith(extraTexts: value)),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          context.tr('Meme-Sets'),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 4),
        if (setPicker case final picker?)
          picker(context)
        else if (format.sets.isEmpty)
          Text(context.tr('Noch kein Meme-Set ausgewählt.'))
        else
          for (final set in format.sets)
            ListTile(
              dense: true,
              leading: const Icon(Icons.collections_outlined),
              title: Text(set.name),
              trailing: IconButton(
                tooltip: context.tr('Set entfernen: {0}', [set.name]),
                icon: const Icon(Icons.remove_circle_outline),
                onPressed: () => onChanged(
                  format.copyWith(
                    sets: [
                      for (final other in format.sets)
                        if (other.id != set.id) other,
                    ],
                  ),
                ),
              ),
            ),
      ],
    ),
  );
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
  Widget build(BuildContext context) => SizedBox(
    width: 220,
    child: TextField(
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
    ),
  );
}
