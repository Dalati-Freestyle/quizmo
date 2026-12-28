/// The three information cards of the live round on the host: the private
/// host note, the solution and what the players answered.
///
/// They used to be lines of plain text in the round panel, and in a real game
/// it was not clear which line was the note, which the solution and which an
/// answer. Each card has its own colour, icon and title now.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/engine/quiz_engine_bloc.dart';
import '../../core/models/models.dart';
import '../../core/sync/clock.dart';
import '../common/player_avatar.dart';
import '../common/creative_gallery.dart';
import '../common/pin_picture.dart';
import '../common/hint_views.dart';
import '../common/question_media_view.dart';
import '../common/question_result_view.dart';
import '../common/snowflake_result_view.dart';
import '../l10n/app_localizations.dart';
import '../common/media_playback.dart';
import '../common/quiz_markdown.dart';
import '../common/location_map.dart';
import '../common/quizmo_theme.dart';

/// The kinds of round information, each with its own look.
///
/// The cards differ by icon and title in their own colour, never by a loud
/// fill or a bar at the edge: during a show the host must tell note, solution
/// and answers apart at a glance without four colours competing with the
/// question.
enum RoundInfoKind {
  note(Icons.sticky_note_2_outlined),
  solution(Icons.verified_outlined),
  answers(Icons.forum_outlined),
  hints(Icons.lightbulb_outline);

  const RoundInfoKind(this.icon);

  final IconData icon;

  /// Accent of this kind in the theme of [context].
  Color accentOf(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return switch (this) {
      RoundInfoKind.note => scheme.onSurfaceVariant,
      RoundInfoKind.solution => QuizmoColors.of(context).success,
      RoundInfoKind.answers => scheme.primary,
      RoundInfoKind.hints => scheme.secondary,
    };
  }
}

/// A quiet card with an icon and a title in the colour of its kind.
class RoundInfoCard extends StatelessWidget {
  const RoundInfoCard({
    required this.kind,
    required this.title,
    required this.child,
    this.subtitle,
    this.subtitleIcon,
    this.subtitleColor,
    this.trailing,
    this.progress,
    super.key,
  });

  final RoundInfoKind kind;
  final String title;
  final String? subtitle;

  /// Icon in front of [subtitle], for a status that must not depend on
  /// colour alone (e.g. the lock of a solution that is still secret).
  final IconData? subtitleIcon;

  /// Colour of [subtitle] and its icon; muted when `null`.
  final Color? subtitleColor;
  final Widget? trailing;

  /// Share (0–1) shown as a thin bar below the header; hidden when `null`.
  final double? progress;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final accent = kind.accentOf(context);
    final statusColor = subtitleColor ?? scheme.onSurfaceVariant;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: QuizmoSpace.xs),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(QuizmoRadius.md),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.7)),
      ),
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: QuizmoSpace.md,
              vertical: QuizmoSpace.sm,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(kind.icon, size: 18, color: accent),
                    const SizedBox(width: QuizmoSpace.sm),
                    Expanded(
                      child: Text(
                        title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: accent,
                        ),
                      ),
                    ),
                    ?trailing,
                  ],
                ),
                if (progress case final value?)
                  Padding(
                    padding: const EdgeInsets.only(top: QuizmoSpace.sm),
                    child: ExcludeSemantics(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(QuizmoRadius.pill),
                        child: LinearProgressIndicator(
                          value: value.clamp(0, 1).toDouble(),
                          minHeight: 4,
                          color: accent,
                        ),
                      ),
                    ),
                  ),
                if (subtitle case final text?)
                  Padding(
                    padding: const EdgeInsets.only(top: QuizmoSpace.xs),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (subtitleIcon case final icon?) ...[
                          Padding(
                            padding: const EdgeInsets.only(top: 1),
                            child: Icon(icon, size: 14, color: statusColor),
                          ),
                          const SizedBox(width: QuizmoSpace.xs),
                        ],
                        Expanded(
                          child: Text(
                            text,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: statusColor,
                              fontWeight: subtitleColor == null
                                  ? FontWeight.w400
                                  : FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: QuizmoSpace.sm),
                DefaultTextStyle.merge(
                  style: theme.textTheme.bodyMedium,
                  child: child,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The host's private note of the question; never sent to players.
class HostNoteCard extends StatelessWidget {
  const HostNoteCard({required this.note, super.key});

  final String note;

  @override
  Widget build(BuildContext context) => RoundInfoCard(
    key: const ValueKey('round-card-note'),
    kind: RoundInfoKind.note,
    title: context.tr('Admin-Notiz'),
    subtitle: context.tr('Nur für dich sichtbar'),
    subtitleIcon: Icons.visibility_off_outlined,
    // Links in notes are for the host and open on a click.
    child: QuizMarkdown(note, openLinks: true, selectable: true),
  );
}

/// The hints of the question on stage, shown to the guests one by one.
class HintsCard extends StatelessWidget {
  const HintsCard({
    required this.game,
    required this.onShow,
    required this.onTakeBack,
    super.key,
  });

  final GameState game;
  final ValueChanged<ShowHintEvent>? onShow;
  final ValueChanged<TakeBackHintEvent>? onTakeBack;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final round = game.round;
    final question = round.question;
    if (question == null || question.hints.isEmpty) {
      return const SizedBox.shrink();
    }
    final shown = round.shownHintCount;
    final next = round.nextHint;
    return RoundInfoCard(
      key: const ValueKey('round-card-hints'),
      kind: RoundInfoKind.hints,
      title: context.tr('Tipps'),
      subtitle: hintStatusText(context, game),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, hint) in question.hints.indexed)
            Opacity(
              opacity: index < shown ? 1 : 0.7,
              child: Padding(
                padding: const EdgeInsets.only(bottom: QuizmoSpace.sm),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      index < shown
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 18,
                      color: theme.colorScheme.onSurfaceVariant,
                      semanticLabel: index < shown
                          ? context.tr('Gezeigt')
                          : context.tr('Noch verdeckt'),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            hintTitle(context, game, index),
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          if (!isBlankMarkdown(hint.text))
                            QuizMarkdown(hint.text),
                          if (hint.media.isNotEmpty)
                            QuestionMediaView(
                              key: ValueKey('host-hint-media-$index'),
                              media: hint.media,
                              // The host previews hints by hand; the
                              // shown ones stop with the host's pause.
                              playback: index < shown
                                  ? MediaPlayback.onDevice(
                                      game,
                                      stopped: index != shown - 1,
                                    )
                                  : MediaPlayback.onDemand,
                              playbackRevision: game.tvMediaRevision,
                              commandRevision: game.tvMediaCommandRevision,
                              maxMediaHeight: hostMediaHeight(context),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              // Tonal on purpose: the round's next step is the only filled
              // button of the live round.
              if (next != null)
                FilledButton.tonalIcon(
                  key: const ValueKey('show-hint'),
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                  onPressed: game.mayChangeHints && onShow != null
                      ? () => onShow!(
                          ShowHintEvent(
                            questionId: question.id,
                            shownHints: shown,
                          ),
                        )
                      : null,
                  icon: const Icon(Icons.lightbulb_outline),
                  label: Text(
                    context.tr('{0} zeigen', [hintTitle(context, game, shown)]),
                  ),
                ),
              if (shown > 0)
                TextButton.icon(
                  key: const ValueKey('take-back-hint'),
                  onPressed: game.mayTakeBackHint && onTakeBack != null
                      ? () => onTakeBack!(
                          TakeBackHintEvent(
                            questionId: question.id,
                            shownHints: shown,
                          ),
                        )
                      : null,
                  icon: const Icon(Icons.undo),
                  label: Text(context.tr('Letzten Tipp zurücknehmen')),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The stored solution of the question on stage.
class SolutionCard extends StatelessWidget {
  const SolutionCard({required this.question, required this.game, super.key});

  final Question question;
  final GameState game;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final revealed = game.round.status == RoundStatus.revealed;
    final label = solutionText(context, question);
    return RoundInfoCard(
      key: const ValueKey('round-card-solution'),
      kind: RoundInfoKind.solution,
      title: context.tr('Lösung'),
      subtitle: revealed
          ? context.tr('Aufgelöst: Spieler sehen die Lösung.')
          : context.tr(
              'Noch geheim: Spieler sehen sie erst bei der Auflösung.',
            ),
      // Lock and warning colour while only the host may know it.
      subtitleIcon: revealed ? Icons.visibility_outlined : Icons.lock_outline,
      subtitleColor: revealed ? null : QuizmoColors.of(context).warning,
      child: game.round.snowflake != null
          ? Text(context.tr('Keine Lösung: Die seltenste Antwort gewinnt.'))
          : label.trim().isEmpty &&
                // A creative task has no solution but a gallery.
                !(question is CreativeQuestion && game.round.gallery.isNotEmpty)
          ? Text(
              context.tr('Keine Lösung hinterlegt.'),
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (label.trim().isNotEmpty)
                  SelectableText(
                    label,
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                // The host sees the place and every guess right away.
                if (question case final LocationQuestion location) ...[
                  const SizedBox(height: 8),
                  LocationResultView(game: game, question: location),
                ],
                // The gallery of a creative task with authors and votes.
                if (question is CreativeQuestion &&
                    game.round.gallery.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  if (game.round.voting)
                    Text(
                      context.tr('Abstimmung läuft: {0} Stimme(n)', [
                        game.round.votes.length,
                      ]),
                    ),
                  CreativeGallery(
                    game: game,
                    resolve: (id) {
                      // Dashboard and preview both provide the engine.
                      try {
                        return context
                            .read<QuizEngineBloc>()
                            .creativeUploads[id];
                      } on Object {
                        return null;
                      }
                    },
                  ),
                ],
                // Likewise the target areas and every spot on the picture.
                if (question case final ImagePinQuestion pin) ...[
                  const SizedBox(height: 8),
                  ImagePinResultView(game: game, question: pin),
                ],
              ],
            ),
    );
  }
}

/// What the players answered: "no question", "waiting for answers" or the
/// answers themselves, including the verdict controls of judged rounds.
class AnswersCard extends StatelessWidget {
  const AnswersCard({required this.game, super.key});

  final GameState game;
  @override
  Widget build(BuildContext context) {
    final round = game.round;
    final question = round.question;
    final theme = Theme.of(context);
    final muted = TextStyle(color: theme.colorScheme.onSurfaceVariant);

    Widget body;
    String? subtitle;
    if (question == null) {
      body = Text(context.tr('Keine Frage aktiv.'), style: muted);
    } else if (game.poker?.betting ?? false) {
      body = Text(
        context.tr('Einsatzphase läuft. Die Antworten folgen danach.'),
        style: muted,
      );
    } else if (round.manualGrading) {
      subtitle = round.verbal
          ? context.tr(
              'Mündlich: Bewertet wird gemeinsam, sobald die Antworten geschlossen sind.',
            )
          : context.tr(
              'Bewertet wird gemeinsam, sobald die Antworten geschlossen sind.',
            );
      body = round.answers.isEmpty
          ? _waiting(context)
          : _WrittenAnswers(question: question, game: game);
    } else if (question is BuzzerQuestion) {
      body = _BuzzerAnswers(game: game);
    } else if (round.snowflake != null) {
      body = round.answers.isEmpty
          ? _waiting(context)
          : SnowflakeResultView(game: game, maxGroups: 50);
    } else {
      body = round.answers.isEmpty
          ? _waiting(context)
          : _WrittenAnswers(question: question, game: game);
    }
    return RoundInfoCard(
      key: const ValueKey('round-card-answers'),
      kind: RoundInfoKind.answers,
      title: context.tr('Antworten der Spieler'),
      subtitle: subtitle,
      // How many answers are in: the number the host looks for while the
      // clock runs, so it is large and has a bar.
      progress: question == null || question is BuzzerQuestion
          ? null
          : switch (game.answerProgress) {
              (:final answered, :final expected, teams: _) =>
                expected == 0 ? 0 : answered / expected,
            },
      trailing: question == null || question is BuzzerQuestion
          ? null
          : Text(
              switch (game.answerProgress) {
                (:final answered, :final expected, teams: true) => context.tr(
                  '{0} / {1} Teams',
                  [answered, expected],
                ),
                (:final answered, :final expected, teams: false) =>
                  '$answered / $expected',
              },
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
      child: round.replacedAnswers.isEmpty || question == null
          ? body
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                body,
                _ReplacedAnswers(question: question, game: game),
              ],
            ),
    );
  }

  Widget _waiting(BuildContext context) => Row(
    children: [
      // Static on purpose: an endless spinner would keep the frame busy.
      Icon(
        Icons.hourglass_empty,
        size: 18,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
      const SizedBox(width: QuizmoSpace.sm),
      Expanded(
        child: Text(
          game.round.status.acceptsInput
              ? context.tr('Warte auf Antworten der Spieler…')
              : context.tr('Keine Antworten eingegangen.'),
        ),
      ),
    ],
  );
}

/// Answers teams replaced in this round; they do not count.
class _ReplacedAnswers extends StatelessWidget {
  const _ReplacedAnswers({required this.question, required this.game});

  final Question question;
  final GameState game;

  @override
  Widget build(BuildContext context) {
    final answers = [...game.round.replacedAnswers]..sort(compareAnswerOrder);
    return ExpansionTile(
      key: const ValueKey('replaced-answers'),
      tilePadding: EdgeInsets.zero,
      dense: true,
      title: Text(context.tr('Frühere Antworten ({0})', [answers.length])),
      children: [
        for (final answer in answers)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(
                '${_nameOf(game, answer.playerId)}: '
                '${answerLabel(answer, question, context: context)}',
              ),
            ),
          ),
      ],
    );
  }
}

/// Media in the host's round monitor: large, but the controls stay close.
double hostMediaHeight(BuildContext context) =>
    (MediaQuery.sizeOf(context).height * 0.42).clamp(160, 460);

String _nameOf(GameState game, String playerId) {
  final player = game.players[playerId];
  final name = player?.name ?? playerId;
  if (game.mode is TeamMode) {
    final team = game.teams[player?.teamId]?.name;
    if (team != null) return '$team · $name';
  }
  return name;
}

/// Automatically scored answers, with their verdict after the reveal.
class _WrittenAnswers extends StatelessWidget {
  const _WrittenAnswers({required this.question, required this.game});

  final Question question;
  final GameState game;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final round = game.round;
    final revealed = round.status == RoundStatus.revealed;
    final ordered = round.answers.values.toList()
      ..sort((a, b) => a.hostTimestampMicros.compareTo(b.hostTimestampMicros));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (question case final MultipleChoiceQuestion choice)
          _ChoiceTally(question: choice, game: game),
        for (final answer in ordered)
          Padding(
            key: ValueKey('host-answer-${answer.playerId}'),
            padding: const EdgeInsets.symmetric(vertical: QuizmoSpace.xs),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (revealed)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(
                      end: QuizmoSpace.sm,
                      top: 1,
                    ),
                    child: _verdictIcon(context, round.accuracyFor(answer)),
                  ),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '${_nameOf(game, answer.playerId)}: ',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        TextSpan(
                          text: answerLabel(answer, question, context: context),
                        ),
                        if (round.adoptedPlayerIds.contains(answer.playerId))
                          TextSpan(
                            text: ' (${context.tr('beim Ablauf übernommen')})',
                            style: const TextStyle(fontStyle: FontStyle.italic),
                          ),
                      ],
                    ),
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

Widget _verdictIcon(BuildContext context, double? accuracy) {
  final scheme = Theme.of(context).colorScheme;
  final colors = QuizmoColors.of(context);
  // Three different shapes: the verdict never depends on colour alone.
  return switch (accuracy) {
    null => Icon(Icons.help_outline, size: 18, color: scheme.onSurfaceVariant),
    1 => Icon(Icons.check_circle, size: 18, color: colors.success),
    0 => Icon(Icons.cancel, size: 18, color: scheme.error),
    _ => Icon(Icons.timelapse, size: 18, color: colors.warning),
  };
}

class _ChoiceTally extends StatelessWidget {
  const _ChoiceTally({required this.question, required this.game});

  final MultipleChoiceQuestion question;
  final GameState game;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final round = game.round;
    final tally = <String, int>{
      for (final option in question.options) option.id: 0,
    };
    for (final answer
        in round.answers.values.whereType<MultipleChoiceAnswer>()) {
      for (final id in answer.selectedOptionIds) {
        tally[id] = (tally[id] ?? 0) + 1;
      }
    }
    final total = round.answers.length;
    return Padding(
      padding: const EdgeInsets.only(bottom: QuizmoSpace.sm),
      child: Column(
        children: [
          for (final option in question.options)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      option.label,
                      style: theme.textTheme.bodyMedium,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: QuizmoSpace.sm),
                  SizedBox(
                    width: 96,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(QuizmoRadius.pill),
                      child: LinearProgressIndicator(
                        value: total == 0 ? 0 : (tally[option.id] ?? 0) / total,
                        minHeight: 8,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 28,
                    child: Text(
                      '${tally[option.id]}',
                      textAlign: TextAlign.end,
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// The buzzer race: who pressed, in which latency adjusted order and who
/// currently has the floor.
class _BuzzerAnswers extends StatelessWidget {
  const _BuzzerAnswers({required this.game});

  final GameState game;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final round = game.round;
    if (round.buzzerQueue.isEmpty && round.buzzerVerdicts.isNotEmpty) {
      // Every press is judged: who was right and who was not.
      final colors = QuizmoColors.of(context);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final MapEntry(key: id, value: verdict)
              in round.buzzerVerdicts.entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  Icon(
                    verdict > 0 ? Icons.check_circle : Icons.cancel,
                    size: 18,
                    color: verdict > 0
                        ? colors.success
                        : theme.colorScheme.error,
                  ),
                  const SizedBox(width: QuizmoSpace.sm),
                  Expanded(
                    child: Text(
                      '${_nameOf(game, id)}: '
                      '${context.tr(verdict > 0 ? 'Richtig' : 'Falsch')}',
                    ),
                  ),
                ],
              ),
            ),
        ],
      );
    }
    if (round.buzzerQueue.isEmpty) {
      return Row(
        children: [
          Icon(Icons.bolt, size: 18, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: QuizmoSpace.sm),
          Expanded(
            child: Text(
              context.tr(switch (round.status) {
                RoundStatus.acceptingAnswers =>
                  "Buzzer armed — nobody pressed yet.",
                RoundStatus.revealed => "Niemand hat geantwortet.",
                RoundStatus.idle ||
                RoundStatus.locked => "Noch keine Antworten.",
              }),
            ),
          ),
        ],
      );
    }
    final active = round.activePlayerId;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Who has the floor: the one thing to read while judging.
        if (active != null)
          Padding(
            padding: const EdgeInsets.only(bottom: QuizmoSpace.sm),
            child: Text(
              context.tr('{0} antwortet jetzt mündlich.', [
                _nameOf(game, active),
              ]),
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        Text(
          context.tr("Latency adjusted ranking"),
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: QuizmoSpace.xs),
        for (final (index, press) in round.buzzerQueue.indexed)
          Container(
            margin: const EdgeInsets.symmetric(vertical: 2),
            padding: const EdgeInsets.symmetric(
              horizontal: QuizmoSpace.md,
              vertical: QuizmoSpace.sm,
            ),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(QuizmoRadius.sm),
              // The buzzer is the amber moment of the show.
              color: round.activePlayerId == press.playerId
                  ? theme.colorScheme.tertiaryContainer
                  : theme.colorScheme.surfaceContainerHigh,
            ),
            child: DefaultTextStyle.merge(
              style: TextStyle(
                color: round.activePlayerId == press.playerId
                    ? theme.colorScheme.onTertiaryContainer
                    : theme.colorScheme.onSurface,
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: 24,
                    child: Text(
                      '${index + 1}.',
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: round.activePlayerId == press.playerId
                            ? theme.colorScheme.onTertiaryContainer
                            : theme.colorScheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  if (round.activePlayerId == press.playerId) ...[
                    Icon(
                      Icons.record_voice_over,
                      size: 16,
                      color: theme.colorScheme.onTertiaryContainer,
                    ),
                    const SizedBox(width: QuizmoSpace.sm),
                  ],
                  PlayerAvatar(press.playerId),
                  Expanded(
                    child: Text(
                      _nameOf(game, press.playerId),
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: round.activePlayerId == press.playerId
                            ? theme.colorScheme.onTertiaryContainer
                            : null,
                        decoration:
                            round.lockedOutPlayerIds.contains(press.playerId)
                            ? TextDecoration.lineThrough
                            : null,
                      ),
                    ),
                  ),
                  Text(
                    index == 0
                        ? context.tr('schnellster')
                        : '+${formatMicrosAsMillis(round.gapToFastest(press).inMicroseconds)}',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: round.activePlayerId == press.playerId
                          ? theme.colorScheme.onTertiaryContainer
                          : theme.colorScheme.onSurfaceVariant,
                      fontWeight: index == 0
                          ? FontWeight.w700
                          : FontWeight.w400,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
