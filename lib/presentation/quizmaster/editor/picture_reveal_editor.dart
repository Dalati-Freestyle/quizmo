/// Editor of the step by step picture reveal of a question (#100).
library;

import 'package:material_ui/material_ui.dart';

import '../../../core/models/models.dart';
import '../../common/quizmo_theme.dart';
import '../../l10n/app_localizations.dart';

class PictureRevealEditor extends StatelessWidget {
  const PictureRevealEditor({
    required this.value,
    required this.onChanged,
    required this.hasPicture,
    super.key,
  });

  /// The settings, `null` when the picture is shown at once.
  final PictureReveal? value;
  final ValueChanged<PictureReveal?> onChanged;

  /// Whether the question media hold a picture that can be revealed.
  final bool hasPicture;

  String _modeLabel(BuildContext context, PictureRevealMode mode) =>
      context.tr(switch (mode) {
        PictureRevealMode.pixelate => 'Verpixelt',
        PictureRevealMode.blur => 'Unscharf',
        PictureRevealMode.tiles => 'Kacheln',
        PictureRevealMode.zoom => 'Ausschnitt (Zoom)',
      });

  @override
  Widget build(BuildContext context) {
    final reveal = value;
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(QuizmoSpace.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SwitchListTile(
              key: const ValueKey('picture-reveal-switch'),
              contentPadding: EdgeInsets.zero,
              title: Text(context.tr('Bild schrittweise aufdecken')),
              subtitle: Text(
                context.tr(
                  'Das erste Bild der Fragemedien startet verdeckt und wird bis zum Ende der Zeit sichtbar, auf allen Geräten gleichzeitig. Das Original ist vorher nicht abrufbar.',
                ),
              ),
              value: reveal != null,
              onChanged: (on) => onChanged(on ? const PictureReveal() : null),
            ),
            if (reveal != null) ...[
              if (!hasPicture)
                Padding(
                  padding: const EdgeInsets.only(top: QuizmoSpace.xs),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.error_outline,
                        size: 18,
                        color: theme.colorScheme.error,
                      ),
                      const SizedBox(width: QuizmoSpace.sm),
                      Expanded(
                        child: Text(
                          context.tr(
                            'Ein JPEG-, PNG- oder WebP-Bild als erstes Bild der Fragemedien hinzufügen.',
                          ),
                          style: TextStyle(color: theme.colorScheme.error),
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: QuizmoSpace.md),
              DropdownButtonFormField<PictureRevealMode>(
                key: const ValueKey('picture-reveal-mode'),
                initialValue: reveal.mode,
                decoration: InputDecoration(labelText: context.tr('Aufdecken')),
                items: [
                  for (final mode in PictureRevealMode.values)
                    DropdownMenuItem(
                      value: mode,
                      child: Text(_modeLabel(context, mode)),
                    ),
                ],
                onChanged: (mode) => onChanged(
                  PictureReveal(
                    mode: mode ?? reveal.mode,
                    duration: reveal.duration,
                    steps: reveal.steps,
                    deductPoints: reveal.deductPoints,
                  ),
                ),
              ),
              const SizedBox(height: QuizmoSpace.md),
              TextFormField(
                key: const ValueKey('picture-reveal-duration'),
                initialValue: reveal.duration == null
                    ? ''
                    : '${reveal.duration!.inSeconds}',
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: context.tr('Dauer in Sekunden'),
                  helperText: context.tr('Leer = Zeitlimit der Frage'),
                ),
                onChanged: (text) {
                  final seconds = int.tryParse(text.trim());
                  onChanged(
                    PictureReveal(
                      mode: reveal.mode,
                      duration: seconds == null
                          ? null
                          : Duration(seconds: seconds),
                      steps: reveal.steps,
                      deductPoints: reveal.deductPoints,
                    ),
                  );
                },
              ),
              const SizedBox(height: QuizmoSpace.md),
              Row(
                children: [
                  SizedBox(
                    width: 160,
                    child: Text(
                      context.tr('Stufen: {0}', [reveal.steps]),
                      style: const TextStyle(
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  Expanded(
                    child: Slider(
                      value: reveal.steps.toDouble(),
                      min: 2,
                      max: 20,
                      divisions: 18,
                      label: '${reveal.steps}',
                      onChanged: (steps) => onChanged(
                        PictureReveal(
                          mode: reveal.mode,
                          duration: reveal.duration,
                          steps: steps.round(),
                          deductPoints: reveal.deductPoints,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              SwitchListTile(
                key: const ValueKey('picture-reveal-deduct'),
                contentPadding: EdgeInsets.zero,
                title: Text(context.tr('Früher antworten bringt mehr Punkte')),
                subtitle: Text(
                  context.tr(
                    'Je mehr vom Bild beim Antworten zu sehen war, desto weniger Punkte (bis zu einem Viertel).',
                  ),
                ),
                value: reveal.deductPoints,
                onChanged: (deduct) => onChanged(
                  PictureReveal(
                    mode: reveal.mode,
                    duration: reveal.duration,
                    steps: reveal.steps,
                    deductPoints: deduct,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
