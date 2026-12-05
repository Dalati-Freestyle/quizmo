/// Status lines of a knock-out session (#102), shared by host, players and TV.
library;

import 'package:flutter/widgets.dart';

import '../../core/models/models.dart';
import '../l10n/app_localizations.dart';

/// "Team A gewinnt den Knock-out!" once only one participant is left, or
/// "Stechen" after everybody remaining missed at once; empty otherwise.
List<String> knockoutLines(BuildContext context, GameState game) {
  final knockout = game.knockout;
  if (knockout == null) return const [];
  final ids = game.participantIds;
  final winner = knockout.winnerOf(ids);
  return [
    if (winner != null)
      context.tr("{0} gewinnt den Knock-out!", [
        game.participantName(winner) ?? winner,
      ])
    else
      context.tr("Noch im Spiel: {0} von {1}", [
        knockout.remaining(ids).length,
        ids.length,
      ]),
    if (knockout.suddenDeaths > 0 && winner == null)
      context.tr(
        "Stechen: Alle verbliebenen Teams lagen gleichzeitig daneben, niemand ist ausgeschieden.",
      ),
  ];
}

/// The own line of a player: lives left, or out and playing for fun.
String? knockoutOwnLine(BuildContext context, GameState game, String? id) {
  final knockout = game.knockout;
  if (knockout == null || id == null) return null;
  return knockout.isOut(id)
      ? context.tr(
          "Ausgeschieden · Ihr könnt zum Spaß weiterraten, verliert aber keine Leben mehr.",
        )
      : context.tr("Ihr habt noch {0} ♥ Leben.", [knockout.livesOf(id)]);
}
