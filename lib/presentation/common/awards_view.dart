/// The awards at the end of a game (#165): words for every kind, the list on
/// the player's page and in the host's report, and the stage of the TV.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/models/award.dart';
import '../l10n/app_localizations.dart';
import '../memes/meme_look.dart' show MemeEntrance;
import 'protocol_labels.dart' show Translate;
import 'quizmo_theme.dart';

/// Title and value of [award] in words.
({String title, String detail}) awardText(Award award, Translate tr) =>
    switch (award) {
      FastestBuzzerAward(:final elapsedMicros) => (
        title: tr('Schnellster Buzzer'),
        detail: tr('{0} Sekunden', [
          DecimalText((elapsedMicros / 1000000).toStringAsFixed(2)),
        ]),
      ),
      BullseyeAward(:final answer) => (
        title: tr('Volltreffer'),
        detail: tr('Am nächsten dran: {0}', [DecimalText(answer)]),
      ),
      ComebackAward(:final from, :final to) => (
        title: tr('Aufholjagd des Abends'),
        detail: tr('Von Platz {0} auf Platz {1}', [from, to]),
      ),
      StreakAward(:final count) => (
        title: tr('Längste Serie'),
        detail: tr('{0} richtige Antworten am Stück', [count]),
      ),
      SnowflakeAward(:final count) => (
        title: tr('Größte Schneeflocke'),
        detail: tr('{0}-mal die seltenste Antwort', [count]),
      ),
      BoldStakeAward(:final chips) => (
        title: tr('Mutigster Einsatz'),
        detail: tr('All-in mit {0} Chips gewonnen', [chips]),
      ),
      TopMemeAward(:final round, :final likes, :final buddies) => (
        title: tr('Beliebtestes Meme'),
        detail: tr('Runde {0} · Likes: {1} · Meme Buddys: {2}', [
          round,
          likes,
          buddies,
        ]),
      ),
      MemeFinaleAward(:final votes) => (
        title: tr('Meme des Abends'),
        detail: tr('Stimmen im Finale: {0}', [votes]),
      ),
    };

/// The picture of [award].
IconData awardIcon(Award award) => switch (award) {
  FastestBuzzerAward() => Icons.bolt,
  BullseyeAward() => Icons.gps_fixed,
  ComebackAward() => Icons.trending_up,
  StreakAward() => Icons.local_fire_department,
  SnowflakeAward() => Icons.ac_unit,
  BoldStakeAward() => Icons.casino,
  TopMemeAward() => Icons.mood,
  MemeFinaleAward() => Icons.emoji_events_outlined,
};

/// The winners of [award], e.g. "Ada, Ben".
String awardWinners(Award award) =>
    award.winners.map((winner) => winner.name).join(', ');

/// The awards as a list; those of [ownIds] stand out.
class AwardsList extends StatelessWidget {
  /// Creates the list.
  const AwardsList({required this.awards, this.ownIds = const {}, super.key});

  final List<Award> awards;

  /// The player and the team looking at it.
  final Set<String> ownIds;

  @override
  Widget build(BuildContext context) => Column(
    key: const ValueKey('awards'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(context.tr('Awards'), style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: QuizmoSpace.sm),
      for (final award in awards) _card(context, award),
    ],
  );

  Widget _card(BuildContext context, Award award) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final own = award.winners.any((winner) => ownIds.contains(winner.id));
    final text = awardText(award, context.tr);
    return Card(
      margin: const EdgeInsets.only(bottom: QuizmoSpace.sm),
      shape: own
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(QuizmoRadius.md),
              side: BorderSide(color: scheme.primary, width: 2),
            )
          : null,
      child: ListTile(
        leading: Icon(awardIcon(award), color: scheme.primary),
        title: Text(
          [text.title, if (own) context.tr('für dich!')].join(' · '),
          style: theme.textTheme.titleSmall,
        ),
        subtitle: Text(
          [
            '${awardWinners(award)}: ${text.detail}',
            ?award.question,
          ].join('\n'),
          maxLines: 4,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }
}

/// The awards on the 1920 × 1080 stage of the TV, one after the other.
class TvAwardsStage extends StatelessWidget {
  /// Creates the stage.
  const TvAwardsStage({required this.awards, super.key});

  final List<Award> awards;

  /// Time between two awards.
  static const step = Duration(milliseconds: 1800);

  /// How long the stage stands before the standings follow.
  static Duration durationFor(int count) =>
      step * count + const Duration(seconds: 6);

  @override
  Widget build(BuildContext context) => Column(
    key: const ValueKey('tv-awards'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        context.tr('Die Awards des Abends'),
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.displaySmall?.copyWith(fontSize: 64),
      ),
      const SizedBox(height: QuizmoSpace.xl),
      Expanded(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (final (index, award) in awards.indexed)
              MemeEntrance(
                trigger: index,
                delay: step * index,
                child: _row(context, award),
              ),
          ],
        ),
      ),
    ],
  );

  Widget _row(BuildContext context, Award award) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final text = awardText(award, context.tr);
    return Container(
      margin: const EdgeInsets.symmetric(vertical: QuizmoSpace.sm),
      padding: const EdgeInsets.symmetric(
        horizontal: QuizmoSpace.xxl,
        vertical: QuizmoSpace.md,
      ),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(QuizmoRadius.lg),
        border: Border.all(color: scheme.outlineVariant, width: 1.5),
      ),
      child: Row(
        children: [
          Icon(awardIcon(award), size: 60, color: scheme.primary),
          const SizedBox(width: QuizmoSpace.xl),
          Expanded(
            flex: 3,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  text.title,
                  style: TextStyle(
                    fontSize: 26,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                Text(
                  awardWinners(award),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.headlineMedium?.copyWith(fontSize: 44),
                ),
              ],
            ),
          ),
          const SizedBox(width: QuizmoSpace.xl),
          Expanded(
            flex: 2,
            child: Text(
              text.detail,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
              style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}
