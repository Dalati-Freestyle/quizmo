/// Style (#162) and brightness (#188) of the app in the settings.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import '../memes/meme_look.dart';
import 'app_look_settings.dart';

class AppStyleChoice extends StatelessWidget {
  const AppStyleChoice({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final settings = AppLookSettings.instance;
    return ValueListenableBuilder<LookStyle>(
      valueListenable: settings.style,
      builder: (context, style, _) => ExpansionTile(
        key: const ValueKey('settings-app-style'),
        tilePadding: EdgeInsets.zero,
        leading: const Icon(Icons.format_paint_outlined),
        title: Text(
          context.tr('Stil der App: {0}', [
            context.tr(memeSkinFor(style).label),
          ]),
        ),
        subtitle: Text(
          context.tr(
            'Gilt außerhalb des Spiels: Menü, Bibliothek, Editor und Einstellungen auf diesem Gerät.',
          ),
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        childrenPadding: const EdgeInsets.only(bottom: QuizmoSpace.md),
        children: [
          LookStylePicker(
            keyPrefix: 'settings-app-style',
            selected: style,
            onChanged: (value) => settings.saveStyle(value!),
          ),
        ],
      ),
    );
  }
}

class AppBrightnessChoice extends StatelessWidget {
  const AppBrightnessChoice({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final settings = AppLookSettings.instance;
    return ValueListenableBuilder<AppBrightness>(
      valueListenable: settings.brightness,
      builder: (context, selected, _) => Padding(
        padding: const EdgeInsets.symmetric(vertical: QuizmoSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(context.tr('Helligkeit'), style: theme.textTheme.bodyLarge),
            const SizedBox(height: QuizmoSpace.sm),
            Wrap(
              spacing: QuizmoSpace.sm,
              runSpacing: QuizmoSpace.sm,
              children: [
                for (final mode in AppBrightness.values)
                  ChoiceChip(
                    key: ValueKey('settings-brightness-${mode.name}'),
                    label: Text(context.tr(mode.label)),
                    selected: mode == selected,
                    onSelected: (_) => settings.saveBrightness(mode),
                  ),
              ],
            ),
            const SizedBox(height: QuizmoSpace.sm),
            Text(
              context.tr(
                'Gilt auf diesem Gerät, auch im Spiel. Arcade und Videokassette sind immer dunkel, die Titelseite immer hell.',
              ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The colour vision mode of this device (#163).
class ColorVisionChoice extends StatelessWidget {
  const ColorVisionChoice({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final settings = AppLookSettings.instance;
    return ValueListenableBuilder<ColorVision>(
      valueListenable: settings.vision,
      builder: (context, selected, _) => Padding(
        padding: const EdgeInsets.symmetric(vertical: QuizmoSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(context.tr('Farbsehen'), style: theme.textTheme.bodyLarge),
            const SizedBox(height: QuizmoSpace.sm),
            Wrap(
              spacing: QuizmoSpace.sm,
              runSpacing: QuizmoSpace.sm,
              children: [
                for (final vision in ColorVision.values)
                  ChoiceChip(
                    key: ValueKey('settings-vision-${vision.name}'),
                    label: Text(context.tr(vision.labelKey)),
                    selected: vision == selected,
                    onSelected: (_) => settings.saveVision(vision),
                  ),
              ],
            ),
            const SizedBox(height: QuizmoSpace.sm),
            Text(
              context.tr(
                'Team- und Statusfarben werden so gewählt, dass du sie unterscheiden kannst. Diagramme bekommen zusätzlich Strichmuster und Formen. Gilt nur auf diesem Gerät; den TV stellt die Spielleitung ein.',
              ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: QuizmoSpace.sm),
            // What the choice does to the first eight team colours.
            Wrap(
              spacing: QuizmoSpace.md,
              runSpacing: QuizmoSpace.xs,
              children: [
                for (final color in TeamColor.values.take(8))
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.circle,
                        size: 14,
                        color: Color(selected.paint(color)),
                      ),
                      const SizedBox(width: QuizmoSpace.xs),
                      Text(context.tr(color.labelKey)),
                    ],
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
