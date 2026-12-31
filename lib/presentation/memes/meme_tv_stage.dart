/// The TV stage of a Meme-Party (#116): the round's status, the meme being
/// rated and the results. Renders from the guest snapshot only; the pictures
/// come from the meme library of the device the TV runs on, or one by one
/// from the LAN host (#192).
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/data/quiz_awards.dart';
import '../../core/models/models.dart';
import '../common/awards_view.dart';
import '../common/host_clock.dart';
import '../common/quizmo_theme.dart';
import '../common/stage_beside.dart';
import '../l10n/app_localizations.dart';
import 'meme_host.dart';
import 'meme_look.dart';
import 'meme_server_access.dart';
import 'meme_view.dart';

/// The main TV stage while a Meme-Party round runs.
class TvMemeStage extends StatelessWidget {
  /// Creates the stage for [game] (a guest snapshot).
  const TvMemeStage({required this.game, super.key});

  /// More memes of a finale are too small to read from the sofa.
  static const maxFinaleMemes = 10;

  final GameState game;

  @override
  Widget build(BuildContext context) => MemeLook(
    style: game.meme!.style,
    design: game.design,
    // Pictures this device lacks are loaded by id when the snapshot shows
    // them.
    child: MemeServerPictures.forTv(
      context,
      game.meme,
      child: Builder(
        builder: (context) => MemeBackdrop(child: _stage(context)),
      ),
    ),
  );

  Widget _stage(BuildContext context) {
    final meme = game.meme!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      key: const ValueKey('tv-meme-stage'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Which round this is, and the clock of the phase at the other end.
        Row(
          children: [
            Expanded(
              flex: 3,
              child: MemeOverline(
                meme.round == 0
                    ? context.tr('Meme-Party')
                    : meme.inFinale
                    ? context.tr('Meme-Party · Finale')
                    : context.tr('Meme-Party · Runde {0} von {1}', [
                        meme.round,
                        meme.rounds,
                      ]),
                size: 24,
                color: scheme.primary,
              ),
            ),
            // The clock takes room only while one runs, so the line beside it
            // is not cut short next to the standings.
            if (meme.deadlineMicros case final deadline?) ...[
              const SizedBox(width: QuizmoSpace.xl),
              Flexible(
                flex: 2,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: _TvCountdown(
                    deadline: deadline,
                    total: memePhaseSeconds(meme),
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: QuizmoSpace.lg),
        // What happens now leads the stage, like the prompt of a question.
        Text(
          // The phones ask it above the names.
          meme.phase == MemePhase.voting &&
                  meme.guessesAuthors &&
                  !meme.votesComplete
              ? context.tr("Bewertet Meme {0} von {1}. Wer war's?", [
                  meme.votingIndex + 1,
                  meme.votingOrder.length,
                ])
              : memePhaseText(context, meme),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.headlineLarge?.copyWith(fontSize: 52),
        ),
        const SizedBox(height: QuizmoSpace.xl),
        Expanded(
          child: switch (meme.phase) {
            MemePhase.lobby => _Announcement(
              text: context.tr('Gleich geht es los.'),
            ),
            MemePhase.writing => _Announcement(
              text: context.tr(
                StageBeside.of(context)
                    ? 'Alle beschriften gerade ihre Vorlage.'
                    : 'Alle beschriften gerade ihre Vorlage auf dem Handy.',
              ),
              // How many memes are in, as a number and one segment each.
              done: meme.entries.length,
              total: meme.assignments.isEmpty
                  ? meme.entries.length
                  : meme.assignments.length,
            ),
            MemePhase.voting => switch (meme.currentEntry) {
              final entry? => Column(
                children: [
                  Expanded(
                    child: Center(
                      // The next meme arrives in the style of the party and
                      // every rating that comes in shows around it.
                      child: MemeFx(
                        kind: MemeFxKind.vote,
                        trigger:
                            '${meme.votingIndex}:${meme.votes['${meme.votingIndex}']?.length ?? 0}',
                        child: MemeEntrance(
                          trigger: meme.votingIndex,
                          child: MemeFrame(
                            radius: QuizmoRadius.lg,
                            seed: meme.votingIndex,
                            scale: 2,
                            child: MemeView.entry(
                              entry,
                              meme.templates[entry.imageId],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: QuizmoSpace.lg),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      ExcludeSemantics(
                        child: Icon(
                          Icons.how_to_vote_outlined,
                          size: 28,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(width: QuizmoSpace.md),
                      Text(
                        context.tr(
                          meme.guessesAuthors
                              ? '{0} Bewertungen · {1} Tipps'
                              : '{0} Bewertungen',
                          [
                            meme.votes['${meme.votingIndex}']?.length ?? 0,
                            if (meme.guessesAuthors)
                              meme.guesses['${meme.votingIndex}']?.length ?? 0,
                          ],
                        ),
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontSize: 24,
                          height: 1.2,
                          color: scheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              null => const SizedBox.shrink(),
            },
            MemePhase.roundResult => _TvRoundResult(
              results: meme.results,
              game: game,
            ),
            MemePhase.finaleShow => switch (meme.finaleMemeOnStage) {
              final result? => Center(
                child: MemeEntrance(
                  trigger: meme.finale!.step,
                  child: MemeFrame(
                    radius: QuizmoRadius.lg,
                    seed: meme.finale!.step,
                    scale: 2,
                    child: MemeView.entry(
                      result.entry,
                      meme.templates[result.entry.imageId],
                      boxes: result.boxes,
                    ),
                  ),
                ),
              ),
              null => const SizedBox.shrink(),
            },
            MemePhase.finaleVote => _TvFinaleVote(game: game),
            MemePhase.finaleResult => _finaleResult(context),
            MemePhase.finished => _TvRoundBests(game: game),
          },
        ),
      ],
    );
  }

  /// The Meme des Abends large, the next two beside it. A meme nobody voted
  /// for is not put on the TV.
  Widget _finaleResult(BuildContext context) {
    final meme = game.meme!;
    final points = memeFinalePointsText(context, meme.finale!);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: _TvRoundResult(
            results: [
              for (final result in meme.finaleResults)
                if (result.points > 0) result,
            ],
            game: game,
            countsVotes: true,
          ),
        ),
        if (points != null) ...[
          const SizedBox(height: QuizmoSpace.lg),
          Text(
            points,
            key: const ValueKey('tv-meme-finale-points'),
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              fontSize: 30,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
        ],
      ],
    );
  }
}

/// The memes of the finale side by side, with the numbers the phones show;
/// a big room gets the counter of votes instead.
class _TvFinaleVote extends StatelessWidget {
  const _TvFinaleVote({required this.game});

  final GameState game;

  @override
  Widget build(BuildContext context) {
    final meme = game.meme!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final memes = meme.finaleMemes;
    final votes = meme.finale?.votes.length ?? 0;
    if (memes.length > TvMemeStage.maxFinaleMemes) {
      return _Announcement(
        text: context.tr(
          StageBeside.of(context)
              ? 'Alle wählen gerade.'
              : 'Alle wählen gerade auf dem Handy.',
        ),
        done: votes,
        total: math.max(votes, game.players.length),
      );
    }
    Widget cell(int index, MemeResult result) => MemeEntrance(
      trigger: result.authorId,
      delay: const Duration(milliseconds: 90) * index,
      child: Column(
        children: [
          Expanded(
            child: Center(
              child: MemeFrame(
                seed: index,
                scale: 1.5,
                child: MemeView.entry(
                  result.entry,
                  meme.templates[result.entry.imageId],
                  boxes: result.boxes,
                ),
              ),
            ),
          ),
          const SizedBox(height: QuizmoSpace.sm),
          Text(
            context.tr('Meme {0}', [index + 1]),
            style: theme.textTheme.titleLarge?.copyWith(
              fontSize: 26,
              height: 1.2,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
    return Column(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final columns = _columns(memes.length, constraints.biggest);
              return Column(
                children: [
                  for (
                    var start = 0;
                    start < memes.length;
                    start += columns
                  ) ...[
                    if (start > 0) const SizedBox(height: QuizmoSpace.lg),
                    Expanded(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          for (
                            var i = start;
                            i < start + columns && i < memes.length;
                            i++
                          ) ...[
                            if (i > start)
                              const SizedBox(width: QuizmoSpace.xl),
                            SizedBox(
                              width:
                                  (constraints.maxWidth -
                                      QuizmoSpace.xl * (columns - 1)) /
                                  columns,
                              child: cell(i, memes[i]),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
        const SizedBox(height: QuizmoSpace.lg),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            ExcludeSemantics(
              child: Icon(
                Icons.how_to_vote_outlined,
                size: 28,
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: QuizmoSpace.md),
            Text(
              memeVotesText(context, votes),
              key: const ValueKey('tv-meme-finale-votes'),
              style: theme.textTheme.titleMedium?.copyWith(
                fontSize: 24,
                height: 1.2,
                color: scheme.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// The columns that leave the most room for [count] pictures in [size].
  static int _columns(int count, Size size) {
    var best = 1;
    var bestHeight = 0.0;
    for (var columns = 1; columns <= count; columns++) {
      final rows = (count / columns).ceil();
      // Most templates are a little wider than high.
      final height = math.min(
        size.height / rows - 60,
        size.width / columns / 1.3,
      );
      if (height > bestHeight) (best, bestHeight) = (columns, height);
    }
    return best;
  }
}

/// The clock of the phase: a line that runs out and the time at its end;
/// the last five seconds turn rose.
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
      builder: (context, seconds) =>
          MemeClock(seconds: seconds, total: total, scale: 2.5),
    );
  }
}

/// A phase without a picture: the sentence in the middle of the stage, and
/// with [total] how many memes are in (a large counter and one segment per
/// player).
class _Announcement extends StatelessWidget {
  const _Announcement({required this.text, this.done = 0, this.total = 0});

  final String text;
  final int done;
  final int total;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (total > 0) ...[
            // Every meme that comes in knocks on the counter.
            MemeEntrance(
              trigger: done,
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: '$done'),
                    TextSpan(
                      text: ' / $total',
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
                key: const ValueKey('tv-meme-progress'),
                maxLines: 1,
                style: theme.textTheme.displayLarge?.copyWith(
                  fontSize: 168,
                  height: 1,
                  letterSpacing: -4,
                  color: scheme.onSurface,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            const SizedBox(height: QuizmoSpace.xl),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 900),
              child: MemeProgressDots(done: done, total: total, scale: 2.5),
            ),
            const SizedBox(height: QuizmoSpace.xxl),
          ],
          Text(
            text,
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontSize: 36,
              fontWeight: FontWeight.w500,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// Time between two memes of a reveal, and the extra beat before the best.
const Duration _revealStep = Duration(milliseconds: 650);
const Duration _revealBeat = Duration(milliseconds: 500);

/// The result of a round: the best meme large, the next two beside it. They
/// appear one after the other, the best one last. Memes that share the first
/// place stand side by side in the same size and appear together.
class _TvRoundResult extends StatelessWidget {
  const _TvRoundResult({
    required this.results,
    required this.game,
    this.countsVotes = false,
  });

  /// The finale: the points of [results] are votes.
  final bool countsVotes;

  /// Most memes that share the first place on one screen.
  static const _maxWinners = 8;

  /// The results of the round, best first.
  final List<MemeResult> results;
  final GameState game;

  @override
  Widget build(BuildContext context) {
    if (results.isEmpty) return const SizedBox.shrink();
    final tied = [
      for (final result in results)
        if (memeResultPlace(results, result) == 1) result,
    ];
    return tied.length > 1
        ? _tie(context, tied)
        : _podium(context, results.take(3).toList());
  }

  String _title(MemeResult result) =>
      '${memeResultPlace(results, result)}. '
      '${game.players[result.authorId]?.name ?? result.authorId}';

  /// Several best memes: the same size for each, the next one smaller where
  /// two leave room for it.
  Widget _tie(BuildContext context, List<MemeResult> tied) {
    final shown = tied.take(_maxWinners).toList();
    final next = tied.length == 2 ? results.skip(2).firstOrNull : null;
    final finale = next == null ? Duration.zero : _revealStep + _revealBeat;
    Widget meme(int seed, MemeResult result) => MemeEntrance(
      trigger: result.authorId,
      delay: finale,
      child: _TvMeme(
        key: ValueKey('tv-meme-winner-${result.authorId}'),
        result: result,
        game: game,
        title: _title(result),
        countsVotes: countsVotes,
        wins: true,
        crowned: false,
        seed: seed,
        delay: finale,
      ),
    );
    // Up to three in one row, more in two rows of equal cells.
    final columns = shown.length <= 3 ? shown.length : (shown.length + 1) ~/ 2;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var start = 0; start < shown.length; start += columns) ...[
          if (start > 0) const SizedBox(height: QuizmoSpace.xl),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // A missing last cell leaves half of its room on each side.
                if (start + columns > shown.length) ...[
                  const Spacer(),
                  const SizedBox(width: QuizmoSpace.xl / 2),
                ],
                for (
                  var i = start;
                  i < start + columns && i < shown.length;
                  i++
                ) ...[
                  if (i > start) const SizedBox(width: QuizmoSpace.xl),
                  Expanded(flex: 2, child: meme(i, shown[i])),
                ],
                if (start + columns > shown.length) ...[
                  const SizedBox(width: QuizmoSpace.xl / 2),
                  const Spacer(),
                ],
                if (next != null) ...[
                  const SizedBox(width: QuizmoSpace.xl),
                  Expanded(
                    child: FractionallySizedBox(
                      heightFactor: 0.7,
                      alignment: Alignment.bottomCenter,
                      child: MemeEntrance(
                        trigger: next.authorId,
                        child: _TvMeme(
                          result: next,
                          game: game,
                          seed: 2,
                          title: _title(next),
                          countsVotes: countsVotes,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
        if (tied.length > shown.length)
          Padding(
            padding: const EdgeInsets.only(top: QuizmoSpace.md),
            child: Text(
              context.tr('… und {0} weitere', [tied.length - shown.length]),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineSmall
                  ?.copyWith(fontSize: 28),
            ),
          ),
      ],
    );
  }

  /// One best meme and the next two.
  Widget _podium(BuildContext context, List<MemeResult> results) {
    // The reveal: the last place first, a beat, then the winner.
    Duration after(int place) => _revealStep * (results.length - 1 - place);
    final finale = results.length == 1 ? Duration.zero : after(0) + _revealBeat;
    final winner = MemeEntrance(
      trigger: results.first.authorId,
      delay: finale,
      child: _TvMeme(
        result: results.first,
        game: game,
        title: _title(results.first),
        countsVotes: countsVotes,
        wins: true,
        delay: finale,
      ),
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
                    child: MemeEntrance(
                      trigger: result.authorId,
                      delay: after(index),
                      child: _TvMeme(
                        result: result,
                        game: game,
                        seed: index,
                        delay: after(index),
                        title: _title(result),
                        countsVotes: countsVotes,
                      ),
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

/// The end of the party: the Meme des Abends if there was a finale, then the
/// best meme of every round, three side by side; a longer party turns the
/// page.
class _TvRoundBests extends StatefulWidget {
  const _TvRoundBests({required this.game});
  final GameState game;

  @override
  State<_TvRoundBests> createState() => _TvRoundBestsState();
}

class _TvRoundBestsState extends State<_TvRoundBests> {
  static const _perPage = 3;

  late final Timer _timer;
  int _page = 0;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 12), (_) {
      if (_bests().length > _perPage) setState(() => _page++);
    });
  }

  /// The memes with their round, `null` for the winners of the finale.
  List<(int?, MemeResult)> _bests() {
    final meme = widget.game.meme!;
    final winners = meme.finale?.winners ?? const <String>[];
    return [
      for (final result in meme.finaleResults)
        if (winners.contains(result.authorId)) (null, result),
      for (final (index, round) in meme.history.indexed)
        if (round.isNotEmpty) (index + 1, round.first),
    ];
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final game = widget.game;
    final all = _bests();
    final pages = (all.length / _perPage).ceil();
    final bests = pages == 0
        ? all
        : all.skip(_page % pages * _perPage).take(_perPage).toList();
    final award = game.showAwards ? memeAward(game) : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (award != null)
          Padding(
            padding: const EdgeInsets.only(bottom: QuizmoSpace.md),
            child: Text(
              '${awardText(award, context.tr).title}: ${awardWinners(award)} '
              '(${awardText(award, context.tr).detail})',
              key: const ValueKey('tv-meme-award'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleLarge?.copyWith(
                fontSize: 34,
                color: scheme.primary,
              ),
            ),
          ),
        Text(
          all.firstOrNull?.$1 == null && all.isNotEmpty
              ? context.tr('Das Meme des Abends und die besten jeder Runde')
              : context.tr('Die besten Memes jeder Runde'),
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
                  // The wall of fame fills up round by round and every
                  // best meme gets its finale once more.
                  child: MemeEntrance(
                    trigger: '$round:${result.authorId}',
                    delay: _revealStep * index,
                    child: _TvMeme(
                      result: result,
                      game: game,
                      seed: round ?? 0,
                      countsVotes: round == null,
                      wins: true,
                      crowned: false,
                      delay: _revealStep * index,
                      // The number is the round here, not a place.
                      label: round == null
                          ? context.tr('Meme des Abends')
                          : context.tr('Runde {0}', [round]),
                      title:
                          game.players[result.authorId]?.name ??
                          result.authorId,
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

/// A meme with its author below: name, points and ratings. The winner has
/// the accent line and its points in the accent colour.
class _TvMeme extends StatelessWidget {
  const _TvMeme({
    required this.result,
    required this.game,
    required this.title,
    this.label,
    this.wins = false,
    this.countsVotes = false,
    this.crowned = true,
    this.seed = 0,
    this.delay = Duration.zero,
    super.key,
  });

  /// When the meme appears in a reveal: its finale and its points wait
  /// that long.
  final Duration delay;

  /// Whether a winner is drawn large with the cup (the best of a round),
  /// or like the others (one of several bests at the end).
  final bool crowned;

  /// Place on the stage, for what differs between frames in a style.
  final int seed;

  final MemeResult result;
  final GameState game;

  /// Name of the author, with the place where there is one.
  final String title;

  /// Small line above the name (the round).
  final String? label;
  final bool wins;

  /// The points of [result] are votes of the finale.
  final bool countsVotes;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final view = MemeView.entry(
      result.entry,
      game.meme!.templates[result.entry.imageId],
      boxes: result.boxes,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: wins
                // The winner arrives last and sets off the style's finale.
                ? MemeFx(
                    kind: MemeFxKind.winner,
                    trigger: result.authorId,
                    playOnAppear: true,
                    delay: delay,
                    child: MemeHighlight(
                      scale: crowned ? 2 : 1.5,
                      seed: seed,
                      child: view,
                    ),
                  )
                : MemeFrame(
                    radius: QuizmoRadius.lg,
                    seed: seed,
                    scale: 1.5,
                    child: view,
                  ),
          ),
        ),
        const SizedBox(height: QuizmoSpace.lg),
        if (label case final label?) MemeOverline(label, size: 20),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (wins && crowned) ...[
              ExcludeSemantics(
                child: Icon(
                  Icons.emoji_events_outlined,
                  size: 44,
                  color: scheme.primary,
                ),
              ),
              const SizedBox(width: QuizmoSpace.md),
            ],
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontSize: wins && crowned ? 44 : 30,
                  height: 1.2,
                ),
              ),
            ),
            const SizedBox(width: QuizmoSpace.lg),
            // The points roll in.
            MemeCountUp(
              value: result.points,
              delay: delay,
              builder: (context, points) => Text(
                countsVotes
                    ? memeVotesText(context, points)
                    : context.tr('{0} Punkte', [points]),
                maxLines: 1,
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontSize: wins && crowned ? 36 : 26,
                  height: 1.2,
                  color: wins ? scheme.primary : scheme.onSurface,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
        // The ratings do not count in the finale. Next to the bests of the
        // rounds their room stays free, so all memes stand on one line.
        if (!countsVotes || label != null) ...[
          const SizedBox(height: QuizmoSpace.xs),
          // Many ratings wrap instead of being cut off.
          Visibility.maintain(
            visible: !countsVotes,
            child: MemeTally(
              result: result,
              size: wins ? 28 : 24,
              fontSize: wins ? 26 : 22,
            ),
          ),
          // Not at the end of the party, where a round has only its name.
          if (label == null)
            if (result.guess case final guess?) ...[
              const SizedBox(height: QuizmoSpace.xs),
              MemeGuessLine(
                guess: guess,
                game: game,
                size: wins ? 28 : 24,
                maxLines: 2,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontSize: wins ? 26 : 22,
                  height: 1.2,
                ),
              ),
            ],
        ],
      ],
    );
  }
}
