/// The style of the app in the settings (#162).
library;

import 'package:flutter/material.dart';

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
