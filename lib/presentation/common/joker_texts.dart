/// Names, rules and play summaries of jokers, shared by editor, host,
/// player and TV views.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../l10n/app_localizations.dart';

/// Every joker kind the editor offers, with its default configuration.
///
/// A new kind is added here; the editor only offers the kinds that
/// `Joker.isSupportedBy` the quiz format.
const List<Joker> kJokerTemplates = [
  CreditJoker(),
  ForcedStakeJoker(),
  DoublePointsJoker(),
  ReduceOptionsJoker(),
  ExtraTimeJoker(),
  AudienceJoker(),
];

/// Display name of [joker].
String jokerName(BuildContext context, Joker joker) => switch (joker) {
  CreditJoker() => context.tr("Kredit-Joker"),
  ForcedStakeJoker() => context.tr("Angriffs-Joker (Zwangseinsatz)"),
  DoublePointsJoker() => context.tr("Doppelte Punkte"),
  ReduceOptionsJoker() => context.tr("Antworten reduzieren"),
  ExtraTimeJoker() => context.tr("Zusatzzeit"),
  AudienceJoker() => context.tr("Publikumsjoker"),
};

/// Icon of [joker].
IconData jokerIcon(Joker joker) => switch (joker) {
  CreditJoker() => Icons.shield_outlined,
  ForcedStakeJoker() => Icons.flash_on_outlined,
  DoublePointsJoker() => Icons.exposure_plus_2,
  ReduceOptionsJoker() => Icons.filter_alt_outlined,
  ExtraTimeJoker() => Icons.more_time,
  AudienceJoker() => Icons.groups_outlined,
};

/// One-sentence rule of [joker] with its configured numbers.
String jokerRule(BuildContext context, Joker joker) => switch (joker) {
  CreditJoker(:final maxLoss) => context.tr(
    "Geht der Einsatz verloren, trägt die Bank den Verlust bis auf {0} Chip(s). In der Einsatzphase spielen.",
    [maxLoss],
  ),
  ForcedStakeJoker(:final stake, :final cost, :final lossFactor) => context.tr(
    "Euer Team zwingt ein anderes Team, genau {0} Chips zu setzen (hat es weniger, geht es all-in). Antwortet es richtig, gibt es die übliche Auszahlung; antwortet es falsch, verliert es das {1}-Fache des Einsatzes. Der Angriff kostet euer Team {2} Chips. Nur in der Einsatzphase spielbar.",
    [stake, lossFactor, cost],
  ),
  DoublePointsJoker(:final doublePenalty) => context.tr(
    doublePenalty
        ? "Vor der Antwort spielen: Die Punkte eures Teams für diese Frage zählen doppelt, Abzüge auch. Nicht bei einem Daily Double."
        : "Vor der Antwort spielen: Die Punkte eures Teams für diese Frage zählen doppelt. Nicht bei einem Daily Double.",
  ),
  ReduceOptionsJoker() => context.tr(
    "Vor der Antwort spielen: Für euer Team verschwindet ein Teil der falschen Antworten. Nur bei Multiple-Choice-Fragen mit einer richtigen Antwort und mindestens drei Optionen.",
  ),
  ExtraTimeJoker(:final seconds) => context.tr(
    "Vor der Antwort spielen: Euer Team hat {0} Sekunden länger Zeit, die anderen nicht. Nur bei Fragen mit festem Zeitlimit.",
    [seconds],
  ),
  AudienceJoker() => context.tr(
    "Vor der Antwort spielen: Euer Team sieht, wie die anderen bisher geantwortet haben (ohne Namen). Nur bei Fragen mit festen Antworten (Auswahl, Wahr/Falsch, Reihenfolge, Zuordnung).",
  ),
};

/// Describes the joker plays of the question on stage, one line each.
List<String> jokerPlayLines(BuildContext context, GameState game) {
  final jokers = game.jokers;
  if (jokers == null) return const [];
  String team(String? id) => game.teams[id]?.name ?? id ?? '?';
  return [
    for (final play in jokers.plays)
      if (jokers.jokerById(play.jokerId) case final joker?)
        switch (joker) {
          CreditJoker() => context.tr("{0} spielt den Kredit-Joker.", [
            team(play.teamId),
          ]),
          // The forced stake is the target's stake: hidden like every
          // other stake unless this device may see it (#81).
          ForcedStakeJoker() => switch (game.poker?.wagers[play.targetTeamId]) {
            final stake? => context.tr(
              "{0} greift {1} an: Zwangseinsatz {2} Chips.",
              [team(play.teamId), team(play.targetTeamId), stake],
            ),
            null => context.tr("{0} greift {1} an: Zwangseinsatz.", [
              team(play.teamId),
              team(play.targetTeamId),
            ]),
          },
          DoublePointsJoker() => context.tr("{0} spielt Doppelte Punkte.", [
            team(play.teamId),
          ]),
          ReduceOptionsJoker() => context.tr(
            "{0} spielt Antworten reduzieren.",
            [team(play.teamId)],
          ),
          ExtraTimeJoker(:final seconds) => context.tr(
            "{0} spielt Zusatzzeit: {1} s länger.",
            [team(play.teamId), seconds],
          ),
          AudienceJoker() => context.tr("{0} fragt das Publikum.", [
            team(play.teamId),
          ]),
        },
  ];
}

/// The answers of the others so far, for the team that asked the audience.
class AudienceView extends StatelessWidget {
  const AudienceView({required this.audience, super.key});

  final Map<String, int> audience;

  @override
  Widget build(BuildContext context) {
    final total = audience.values.fold(0, (a, b) => a + b);
    final entries = audience.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              context.tr('Publikum ({0} Antworten)', [total]),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            for (final entry in entries)
              if (total > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(
                    children: [
                      Expanded(flex: 2, child: Text(entry.key)),
                      Expanded(
                        flex: 3,
                        child: LinearProgressIndicator(
                          value: entry.value / total,
                          semanticsLabel: entry.key,
                          semanticsValue: '${entry.value}',
                        ),
                      ),
                      SizedBox(
                        width: 48,
                        child: Text(
                          ' ${(entry.value * 100 / total).round()} %',
                        ),
                      ),
                    ],
                  ),
                ),
          ],
        ),
      ),
    );
  }
}
