/// Names, rules and play summaries of jokers, shared by editor, host,
/// player and TV views.
library;

import 'package:flutter/material.dart';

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
];

/// Display name of [joker].
String jokerName(BuildContext context, Joker joker) => switch (joker) {
  CreditJoker() => context.tr("Kredit-Joker"),
  ForcedStakeJoker() => context.tr("Angriffs-Joker (Zwangseinsatz)"),
  DoublePointsJoker() => context.tr("Doppelte Punkte"),
  ReduceOptionsJoker() => context.tr("Antworten reduzieren"),
};

/// Icon of [joker].
IconData jokerIcon(Joker joker) => switch (joker) {
  CreditJoker() => Icons.shield_outlined,
  ForcedStakeJoker() => Icons.flash_on_outlined,
  DoublePointsJoker() => Icons.exposure_plus_2,
  ReduceOptionsJoker() => Icons.filter_alt_outlined,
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
        },
  ];
}
