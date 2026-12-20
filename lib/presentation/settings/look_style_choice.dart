/// The style of this device in the settings (#149).
library;

import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import '../memes/meme_look.dart';
import 'look_style_settings.dart';

class LookStyleChoice extends StatefulWidget {
  const LookStyleChoice({super.key});

  @override
  State<LookStyleChoice> createState() => _LookStyleChoiceState();
}

class _LookStyleChoiceState extends State<LookStyleChoice> {
  final settings = LookStyleSettings.instance;

  @override
  void initState() {
    super.initState();
    settings.load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ValueListenableBuilder<LookStyle?>(
      valueListenable: settings.choice,
      // Folded by default: ten previews would push every other setting
      // down.
      builder: (context, choice, _) => ExpansionTile(
        key: const ValueKey('settings-style'),
        tilePadding: EdgeInsets.zero,
        leading: const Icon(Icons.palette_outlined),
        title: Text(
          choice == null
              ? context.tr('Wie die Spielleitung')
              : context.tr(memeSkinFor(choice).label),
        ),
        subtitle: Text(
          context.tr(
            'So sehen Quiz und Meme-Party auf diesem Gerät aus. Standard ist der Stil, den die Spielleitung wählt; der TV folgt immer ihr.',
          ),
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        childrenPadding: const EdgeInsets.only(bottom: QuizmoSpace.md),
        children: [
          LookStylePicker(
            keyPrefix: 'settings-style',
            selected: choice,
            hostLabel: context.tr('Wie die Spielleitung'),
            onChanged: settings.save,
          ),
        ],
      ),
    );
  }
}
