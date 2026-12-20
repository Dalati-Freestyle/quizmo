import 'package:material_ui/material_ui.dart';

import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import 'player_session_cubit.dart';

class SubmissionStatusView extends StatelessWidget {
  const SubmissionStatusView({required this.state, super.key});

  final PlayerSessionState state;

  @override
  Widget build(BuildContext context) {
    final (icon, message) = switch (state.submissionStatus) {
      SubmissionStatus.idle => (Icons.edit_outlined, ''),
      SubmissionStatus.sending => (
        Icons.schedule,
        'Sending. Waiting for host confirmation...',
      ),
      SubmissionStatus.uncertain => (
        Icons.help_outline,
        'Confirmation missing. Your answer may not have arrived.',
      ),
      SubmissionStatus.accepted when !state.isConnected => (
        Icons.history,
        'Last confirmed: the host accepted your submission.',
      ),
      SubmissionStatus.accepted => (
        Icons.check_circle_outline,
        'The host accepted your submission.',
      ),
      SubmissionStatus.rejected => (
        Icons.error_outline,
        'No submission accepted. Answer again if the round is still open.',
      ),
    };
    if (message.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = QuizmoColors.of(context);
    final (background, foreground) = switch (state.submissionStatus) {
      SubmissionStatus.accepted when state.isConnected => (
        colors.successContainer,
        colors.onSuccessContainer,
      ),
      SubmissionStatus.uncertain => (
        colors.warningContainer,
        colors.onWarningContainer,
      ),
      SubmissionStatus.rejected => (
        scheme.errorContainer,
        scheme.onErrorContainer,
      ),
      _ => (scheme.surfaceContainerHigh, scheme.onSurface),
    };
    return Semantics(
      liveRegion: true,
      child: AnimatedContainer(
        duration: QuizmoMotion.of(context, QuizmoMotion.base),
        color: background,
        padding: const EdgeInsets.symmetric(
          horizontal: QuizmoSpace.lg,
          vertical: QuizmoSpace.sm,
        ),
        child: Row(
          children: [
            Icon(icon, size: 20, color: foreground),
            const SizedBox(width: QuizmoSpace.sm),
            Expanded(
              child: Text(
                context.tr(message),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: foreground,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
