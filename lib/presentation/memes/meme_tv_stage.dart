/// The TV stage of a Meme-Party (#116): the round's status, the meme being
/// rated and the results. Renders from the guest snapshot only; the pictures
/// come from the meme library of the device the TV runs on (the host's).
library;

import 'package:flutter/material.dart';

import '../../core/models/models.dart';
import '../common/host_clock.dart';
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
    final title = theme.textTheme.displaySmall?.copyWith(
      fontSize: 52,
      fontWeight: FontWeight.w800,
    );
    final body = theme.textTheme.headlineSmall?.copyWith(fontSize: 32);
    return Column(
      key: const ValueKey('tv-meme-stage'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          meme.round == 0
              ? context.tr('Meme-Party')
              : context.tr('Meme-Party · Runde {0} von {1}', [
                  meme.round,
                  meme.rounds,
                ]),
          style: title,
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(child: Text(memePhaseText(context, meme), style: body)),
            if (meme.deadlineMicros case final deadline?)
              _TvCountdown(deadline: deadline, style: body),
          ],
        ),
        const SizedBox(height: 24),
        Expanded(
          child: switch (meme.phase) {
            MemePhase.lobby || MemePhase.writing => Center(
              child: Text(
                meme.phase == MemePhase.writing
                    ? context.tr(
                        'Alle beschriften gerade ihre Vorlage auf dem Handy.',
                      )
                    : context.tr('Gleich geht es los.'),
                style: body,
                textAlign: TextAlign.center,
              ),
            ),
            MemePhase.voting => switch (meme.currentEntry) {
              final entry? => Column(
                children: [
                  Expanded(
                    child: Center(
                      child: MemeView.entry(
                        entry,
                        meme.templates[entry.imageId],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    context.tr('{0} Bewertungen', [
                      meme.votes['${meme.votingIndex}']?.length ?? 0,
                    ]),
                    style: body,
                  ),
                ],
              ),
              null => const SizedBox.shrink(),
            },
            MemePhase.roundResult => _TvResults(
              results: meme.results,
              game: game,
            ),
            MemePhase.finished => _TvResults(
              results: [
                for (final round in meme.history)
                  if (round.isNotEmpty) round.first,
              ],
              game: game,
              caption: context.tr('Die besten Memes jeder Runde'),
            ),
          },
        ),
      ],
    );
  }
}

class _TvCountdown extends StatelessWidget {
  const _TvCountdown({required this.deadline, this.style});
  final int deadline;
  final TextStyle? style;
  @override
  Widget build(BuildContext context) {
    final now = HostClock.maybeOf(context);
    if (now == null) return const SizedBox.shrink();
    return StreamBuilder<int>(
      stream: Stream.periodic(const Duration(milliseconds: 500), (i) => i),
      builder: (context, _) {
        final seconds = ((deadline - now()) / 1000000).ceil();
        return Text(
          context.tr('Noch {0} s', [seconds < 0 ? 0 : seconds]),
          style: style,
        );
      },
    );
  }
}

class _TvResults extends StatelessWidget {
  const _TvResults({required this.results, required this.game, this.caption});
  final List<MemeResult> results;
  final GameState game;
  final String? caption;

  @override
  Widget build(BuildContext context) {
    final meme = game.meme!;
    final shown = results.take(3).toList();
    final style = Theme.of(context).textTheme.headlineSmall
        ?.copyWith(fontSize: 28);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (caption case final text?) Text(text, style: style),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (index, result) in shown.indexed)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Flexible(
                          child: MemeView.entry(
                            result.entry,
                            meme.templates[result.entry.imageId],
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '${index + 1}. ${game.players[result.authorId]?.name ?? result.authorId}',
                          style: style?.copyWith(fontWeight: FontWeight.w800),
                        ),
                        Text(
                          context.tr('{0} Punkte', [result.points]),
                          style: style,
                        ),
                        Text(
                          memeTallyText(context, result),
                          style: style?.copyWith(fontSize: 22),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
