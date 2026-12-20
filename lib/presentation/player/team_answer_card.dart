import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../common/question_result_view.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import 'player_session_cubit.dart';

/// Shows the answer that counts for the team, who sent it, and offers to send
/// the own answer again after somebody replaced it.
class TeamAnswerCard extends StatelessWidget {
  const TeamAnswerCard({
    required this.state,
    required this.onResend,
    super.key,
  });

  final PlayerSessionState state;

  /// Sends the own last answer again.
  final ValueChanged<AnswerSubmission> onResend;

  @override
  Widget build(BuildContext context) {
    final question = state.question;
    final answers = state.answers;
    final valid = answers?.valid;
    if (question == null ||
        answers == null ||
        valid == null ||
        !state.sharesTeamAnswer ||
        state.roundStatus == RoundStatus.revealed) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final mine = valid.playerId == state.playerId;
    final name = state.game?.players[valid.playerId]?.name ?? valid.playerId;
    final own = answers.own;
    final replaced = !mine && own != null && !sameAnswerContent(own, valid);
    return Card(
      key: const ValueKey('team-answer'),
      margin: const EdgeInsets.only(top: QuizmoSpace.lg),
      color: scheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(QuizmoSpace.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.groups, color: scheme.onSecondaryContainer),
                const SizedBox(width: QuizmoSpace.md),
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      context.tr('Gültige Teamantwort: {0} (von {1})', [
                        answerLabel(valid, question, context: context),
                        mine ? context.tr('dir') : name,
                      ]),
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: scheme.onSecondaryContainer,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (replaced) ...[
              const SizedBox(height: QuizmoSpace.sm),
              Text(
                context.tr('{0} hat die Teamantwort geändert.', [name]),
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: scheme.onSecondaryContainer,
                ),
              ),
            ],
            if (answers.isFinal) ...[
              const SizedBox(height: QuizmoSpace.sm),
              Text(
                context.tr(
                  'Die Spielleitung hat eure Antwort schon bewertet. Sie kann nicht mehr geändert werden.',
                ),
                style: TextStyle(color: scheme.onSecondaryContainer),
              ),
            ] else if (replaced && state.mayEditAnswer) ...[
              const SizedBox(height: QuizmoSpace.sm),
              OutlinedButton.icon(
                key: const ValueKey('resend-own-answer'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 48),
                  foregroundColor: scheme.onSecondaryContainer,
                ),
                onPressed: () => onResend(own),
                icon: const Icon(Icons.replay),
                label: Text(context.tr('Meine Antwort wieder einsetzen')),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Tells that input which was never sent counts, because the answers closed.
class AdoptedAnswerCard extends StatelessWidget {
  const AdoptedAnswerCard({required this.state, super.key});

  final PlayerSessionState state;

  @override
  Widget build(BuildContext context) {
    final answers = state.answers;
    final valid = answers?.valid;
    if (answers == null || valid == null || !answers.isAdopted) {
      return const SizedBox.shrink();
    }
    final mine = valid.playerId == state.playerId;
    final scheme = Theme.of(context).colorScheme;
    return Card(
      key: const ValueKey('adopted-answer'),
      margin: const EdgeInsets.only(top: QuizmoSpace.lg),
      color: scheme.tertiaryContainer,
      child: Semantics(
        liveRegion: true,
        child: Padding(
          padding: const EdgeInsets.all(QuizmoSpace.lg),
          child: Row(
            children: [
              Icon(Icons.hourglass_bottom, color: scheme.onTertiaryContainer),
              const SizedBox(width: QuizmoSpace.md),
              Expanded(
                child: Text(
                  style: TextStyle(
                    color: scheme.onTertiaryContainer,
                    fontWeight: FontWeight.w600,
                  ),
                  mine
                      ? context.tr(
                          'Zeit abgelaufen: Deine Eingabe wurde übernommen.',
                        )
                      : context.tr(
                          'Zeit abgelaufen: Die Eingabe von {0} wurde übernommen.',
                          [
                            state.game?.players[valid.playerId]?.name ??
                                valid.playerId,
                          ],
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
