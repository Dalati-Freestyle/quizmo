import 'package:material_ui/material_ui.dart';

import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';

/// Tells the player that the host gets the technical log of this device
/// (#227). Shown in the lobby and at the end, never during a question.
class DiagnosticsNotice extends StatelessWidget {
  const DiagnosticsNotice({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      key: const ValueKey('diagnostics-notice'),
      padding: const EdgeInsets.symmetric(
        horizontal: QuizmoSpace.lg,
        vertical: QuizmoSpace.xs,
      ),
      child: Text(
        context.tr(
          'Die Spielleitung bekommt ein technisches Protokoll dieses Geräts (Verbindung und Fehler, keine Antworten oder Chats).',
        ),
        textAlign: TextAlign.center,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
