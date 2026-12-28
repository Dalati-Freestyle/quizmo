import 'package:material_ui/material_ui.dart';

import '../../core/net/quiz_client.dart';
import '../l10n/app_localizations.dart';
import 'quizmo_theme.dart';

class ConnectionStatusView extends StatelessWidget {
  const ConnectionStatusView({required this.status, super.key});

  final QuizClientStatus status;

  /// What this line says while the device reconnects; nobody needs to say
  /// it a second time.
  static const reconnectingMessage =
      'Connection interrupted. Reconnecting to the room...';

  @override
  Widget build(BuildContext context) {
    final (icon, message) = switch (status) {
      QuizClientStatus.connecting => (
        Icons.wifi_find,
        'Connecting to the host...',
      ),
      QuizClientStatus.connected => (Icons.wifi, 'Connected to the host'),
      QuizClientStatus.reconnecting => (Icons.sync, reconnectingMessage),
      QuizClientStatus.closed => (Icons.link_off, 'Connection ended'),
      QuizClientStatus.disconnected ||
      QuizClientStatus.failed => (Icons.wifi_off, 'Not connected'),
    };
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = QuizmoColors.of(context);
    // Quiet while all is well; a problem gets a tinted band. The icon and
    // the words carry the state, the colour only supports them.
    final (background, foreground, iconColor) = switch (status) {
      QuizClientStatus.connected => (
        null,
        scheme.onSurfaceVariant,
        colors.success,
      ),
      QuizClientStatus.connecting => (
        null,
        scheme.onSurfaceVariant,
        scheme.primary,
      ),
      QuizClientStatus.reconnecting => (
        colors.warningContainer,
        colors.onWarningContainer,
        colors.onWarningContainer,
      ),
      QuizClientStatus.closed ||
      QuizClientStatus.disconnected ||
      QuizClientStatus.failed => (
        null,
        scheme.onSurfaceVariant,
        scheme.onSurfaceVariant,
      ),
    };
    return Semantics(
      liveRegion: true,
      child: AnimatedContainer(
        duration: QuizmoMotion.of(context, QuizmoMotion.base),
        color: background ?? scheme.surface.withValues(alpha: 0),
        padding: const EdgeInsets.symmetric(
          horizontal: QuizmoSpace.lg,
          vertical: QuizmoSpace.sm,
        ),
        child: Row(
          children: [
            Icon(icon, size: 18, color: iconColor),
            const SizedBox(width: QuizmoSpace.sm),
            Expanded(
              child: Text(
                context.tr(message),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: foreground,
                  fontWeight: background == null
                      ? FontWeight.w400
                      : FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
