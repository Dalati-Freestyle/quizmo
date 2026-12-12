/// The TV stage of a Meme-Party (#116): the round's status, the meme being
/// rated and the results. Renders from the guest snapshot only; the pictures
/// come from the meme library of the device the TV runs on (the host's).
library;

import 'package:flutter/material.dart';

import '../../core/models/models.dart';
import '../common/circus.dart';
import '../common/host_clock.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import 'meme_host.dart';
import 'meme_view.dart';

/// The main TV stage while a Meme-Party round runs.
class TvMemeStage extends StatelessWidget {
  /// Creates the stage for [game] (a guest snapshot).
  const TvMemeStage({required this.game, super.key});

  final GameState game;

  @override
  Widget build(BuildContext context) {
    final meme = game.meme!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      key: const ValueKey('tv-meme-stage'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Which round this is, and the clock of the phase next to it.
        Row(
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: _StagePill(
                icon: Icons.mood,
                label: meme.round == 0
                    ? context.tr('Meme-Party')
                    : context.tr('Meme-Party · Runde {0} von {1}', [
                        meme.round,
                        meme.rounds,
                      ]),
                color: scheme.primaryContainer,
                foreground: scheme.onPrimaryContainer,
              ),
            ),
            const SizedBox(width: QuizmoSpace.xl),
            Expanded(
              child: switch (meme.deadlineMicros) {
                final deadline? => _TvCountdown(
                  deadline: deadline,
                  total: memePhaseSeconds(meme),
                ),
                null => const SizedBox.shrink(),
              },
            ),
          ],
        ),
        const SizedBox(height: QuizmoSpace.xl),
        // What happens now leads the stage, like the prompt of a question.
        Text(
          memePhaseText(context, meme),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.headlineLarge?.copyWith(fontSize: 52),
        ),
        const SizedBox(height: QuizmoSpace.xl),
        Expanded(
          child: switch (meme.phase) {
            MemePhase.lobby => _Announcement(
              icon: Icons.mood,
              text: context.tr('Gleich geht es los.'),
            ),
            MemePhase.writing => _Announcement(
              icon: Icons.edit_note,
              text: context.tr(
                'Alle beschriften gerade ihre Vorlage auf dem Handy.',
              ),
              // A bulb for every meme that is in.
              bulbs: meme.entries.length,
            ),
            MemePhase.voting => switch (meme.currentEntry) {
              final entry? => Column(
                children: [
                  Expanded(
                    child: Center(
                      // The meme on stage on the show sign; the bulbs run
                      // for a moment whenever the next one comes up.
                      child: MarqueeFrame(
                        bulb: 10,
                        gap: 20,
                        inset: 22,
                        chaseFor: const Duration(seconds: 3),
                        chaseKey: meme.votingIndex,
                        child: MemeFrame(
                          child: MemeView.entry(
                            entry,
                            meme.templates[entry.imageId],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: QuizmoSpace.lg),
                  _StagePill(
                    icon: Icons.how_to_vote_outlined,
                    label: context.tr('{0} Bewertungen', [
                      meme.votes['${meme.votingIndex}']?.length ?? 0,
                    ]),
                  ),
                ],
              ),
              null => const SizedBox.shrink(),
            },
            MemePhase.roundResult => _TvRoundResult(
              results: meme.results.take(3).toList(),
              game: game,
            ),
            MemePhase.finished => _TvRoundBests(game: game),
          },
        ),
      ],
    );
  }
}

/// A label on a fully rounded fill, as on the question stage.
class _StagePill extends StatelessWidget {
  const _StagePill({
    required this.label,
    this.icon,
    this.color,
    this.foreground,
  });

  final String label;
  final IconData? icon;

  /// Fill; a step of the surface ladder by default.
  final Color? color;

  /// Text and icon colour: the `on*` partner of [color].
  final Color? foreground;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ink = foreground ?? scheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: QuizmoSpace.xl,
        vertical: QuizmoSpace.md,
      ),
      decoration: BoxDecoration(
        color: color ?? scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(QuizmoRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            ExcludeSemantics(child: Icon(icon, size: 28, color: ink)),
            const SizedBox(width: QuizmoSpace.md),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(
                fontSize: 24,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
                height: 1.2,
                color: ink,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The clock of the phase: the fuse burns down from both ends, the seconds
/// stand next to it; the last five turn red.
class _TvCountdown extends StatelessWidget {
  const _TvCountdown({required this.deadline, required this.total});
  final int deadline;
  final int total;
  @override
  Widget build(BuildContext context) {
    final now = HostClock.maybeOf(context);
    if (now == null) return const SizedBox.shrink();
    return MemeSecondsLeft(
      deadlineMicros: deadline,
      now: now,
      builder: (context, seconds) {
        final theme = Theme.of(context);
        final scheme = theme.colorScheme;
        final urgent = seconds <= 5;
        final accent = urgent ? scheme.tertiary : scheme.primary;
        return Row(
          children: [
            ExcludeSemantics(
              child: Icon(
                urgent ? Icons.timer : Icons.timer_outlined,
                size: 44,
                color: accent,
              ),
            ),
            const SizedBox(width: QuizmoSpace.lg),
            Expanded(
              child: total > 0
                  ? FuseBar(
                      remaining: seconds / total,
                      urgent: urgent,
                      height: 14,
                    )
                  : const SizedBox.shrink(),
            ),
            const SizedBox(width: QuizmoSpace.xl),
            Text(
              context.tr('Noch {0} s', [seconds]),
              maxLines: 1,
              style: theme.textTheme.headlineLarge?.copyWith(
                fontSize: 40,
                height: 1,
                color: urgent ? accent : scheme.onSurface,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// A phase without a picture: a lit sign, the sentence, and with [bulbs] one
/// lit bulb per meme that came in.
class _Announcement extends StatelessWidget {
  const _Announcement({required this.icon, required this.text, this.bulbs = 0});

  final IconData icon;
  final String text;
  final int bulbs;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = QuizmoColors.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ExcludeSemantics(
            child: Spotlight(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  QuizmoSpace.xxxl * 2,
                  QuizmoSpace.xxxl,
                  QuizmoSpace.xxxl * 2,
                  QuizmoSpace.xl,
                ),
                child: Container(
                  width: 168,
                  height: 168,
                  decoration: BoxDecoration(
                    color: colors.marquee,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(icon, size: 104, color: colors.onMarquee),
                ),
              ),
            ),
          ),
          const SizedBox(height: QuizmoSpace.xl),
          Text(
            text,
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontSize: 36,
              color: scheme.onSurfaceVariant,
            ),
          ),
          // Keeps its height, so the sentence does not jump with the first
          // meme.
          const SizedBox(height: QuizmoSpace.xl),
          SizedBox(
            height: 40,
            child: ExcludeSemantics(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var index = 0; index < bulbs && index < 24; index++)
                    Container(
                      width: 22,
                      height: 22,
                      margin: const EdgeInsets.symmetric(
                        horizontal: QuizmoSpace.md,
                      ),
                      decoration: BoxDecoration(
                        color: colors.stageGlow,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: colors.stageGlow.withValues(alpha: 0.22),
                          width: 8,
                          strokeAlign: BorderSide.strokeAlignOutside,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The result of a round: the best meme large on the show sign, the next two
/// beside it.
class _TvRoundResult extends StatelessWidget {
  const _TvRoundResult({required this.results, required this.game});

  /// The best three (or fewer), best first.
  final List<MemeResult> results;
  final GameState game;

  @override
  Widget build(BuildContext context) {
    if (results.isEmpty) return const SizedBox.shrink();
    final winner = _TvMeme(
      result: results.first,
      game: game,
      title:
          '1. ${game.players[results.first.authorId]?.name ?? results.first.authorId}',
      wins: true,
    );
    if (results.length == 1) {
      return Center(
        child: FractionallySizedBox(widthFactor: 0.7, child: winner),
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(flex: 7, child: winner),
        const SizedBox(width: QuizmoSpace.xxl),
        Expanded(
          flex: 5,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (index, result) in results.indexed.skip(1)) ...[
                if (index > 1) const SizedBox(height: QuizmoSpace.xl),
                Expanded(
                  // A single runner-up does not outgrow the winner.
                  child: FractionallySizedBox(
                    heightFactor: results.length == 2 ? 0.8 : 1,
                    alignment: Alignment.bottomCenter,
                    child: _TvMeme(
                      result: result,
                      game: game,
                      title:
                          '${index + 1}. ${game.players[result.authorId]?.name ?? result.authorId}',
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// The end of the party: the best meme of every round, side by side.
class _TvRoundBests extends StatelessWidget {
  const _TvRoundBests({required this.game});
  final GameState game;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final bests = [
      for (final (index, round) in game.meme!.history.indexed)
        if (round.isNotEmpty) (index + 1, round.first),
    ].take(3).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.tr('Die besten Memes jeder Runde'),
          style: theme.textTheme.headlineSmall?.copyWith(
            fontSize: 30,
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: QuizmoSpace.lg),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (final (index, (round, result)) in bests.indexed) ...[
                if (index > 0) const SizedBox(width: QuizmoSpace.xl),
                Flexible(
                  child: _TvMeme(
                    result: result,
                    game: game,
                    // The number is the round here, not a place.
                    label: context.tr('Runde {0}', [round]),
                    title:
                        game.players[result.authorId]?.name ?? result.authorId,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// A meme with the plate of its author below: name, points and ratings.
/// The winner's plate is lit and its meme stands on the show sign.
class _TvMeme extends StatelessWidget {
  const _TvMeme({
    required this.result,
    required this.game,
    required this.title,
    this.label,
    this.wins = false,
  });

  final MemeResult result;
  final GameState game;

  /// Name of the author, with the place where there is one.
  final String title;

  /// Small line above the name (the round).
  final String? label;
  final bool wins;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = QuizmoColors.of(context);
    final onPlate = wins ? colors.onMarquee : scheme.onSurface;
    final quiet = wins ? colors.onMarquee : scheme.onSurfaceVariant;
    final picture = MemeFrame(
      child: MemeView.entry(
        result.entry,
        game.meme!.templates[result.entry.imageId],
        boxes: result.boxes,
      ),
    );
    final points = Text(
      context.tr('{0} Punkte', [result.points]),
      maxLines: 1,
      style: theme.textTheme.headlineSmall?.copyWith(
        fontSize: wins ? 34 : 26,
        height: 1.15,
        color: onPlate,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    final tally = MemeTally(
      result: result,
      size: wins ? 28 : 24,
      fontSize: wins ? 26 : 22,
      color: quiet,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: wins
                ? MarqueeFrame(
                    bulb: 10,
                    gap: 20,
                    inset: 22,
                    chaseFor: const Duration(seconds: 5),
                    chaseKey: result.authorId,
                    child: picture,
                  )
                : picture,
          ),
        ),
        SizedBox(height: wins ? QuizmoSpace.sm : QuizmoSpace.md),
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: QuizmoSpace.xl,
            vertical: QuizmoSpace.md,
          ),
          decoration: BoxDecoration(
            color: wins ? colors.marquee : scheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(QuizmoRadius.lg),
            border: wins
                ? null
                : Border.all(color: scheme.outlineVariant, width: 1.5),
          ),
          child: wins
              ? Row(
                  children: [
                    ExcludeSemantics(
                      child: Icon(Icons.emoji_events, size: 56, color: onPlate),
                    ),
                    const SizedBox(width: QuizmoSpace.lg),
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.headlineMedium?.copyWith(
                          fontSize: 40,
                          color: onPlate,
                        ),
                      ),
                    ),
                    const SizedBox(width: QuizmoSpace.lg),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        points,
                        const SizedBox(height: QuizmoSpace.xs),
                        tally,
                      ],
                    ),
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (label case final label?)
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 22,
                          height: 1.2,
                          color: quiet,
                        ),
                      ),
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontSize: 30,
                        fontWeight: FontWeight.w700,
                        height: 1.2,
                        color: onPlate,
                      ),
                    ),
                    const SizedBox(height: QuizmoSpace.xs),
                    // Many ratings wrap below the points instead of being
                    // cut off.
                    Row(
                      children: [
                        points,
                        const SizedBox(width: QuizmoSpace.md),
                        Expanded(
                          child: Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: tally,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}
