import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';

import '../l10n/app_localizations.dart';

import '../../core/models/models.dart';

class SessionNotifications extends StatefulWidget {
  const SessionNotifications({
    required this.game,
    required this.child,
    this.playerId,
    super.key,
  });
  final GameState? game;
  final String? playerId;
  final Widget child;

  @override
  State<SessionNotifications> createState() => _SessionNotificationsState();
}

class _SessionNotificationsState extends State<SessionNotifications> {
  bool _placementShown = false;

  @override
  void initState() {
    super.initState();
    _notify(null);
  }

  @override
  void didUpdateWidget(SessionNotifications oldWidget) {
    super.didUpdateWidget(oldWidget);
    _notify(oldWidget.game);
  }

  void _notify(GameState? previous) {
    final game = widget.game;
    if (game == null) return;
    if (!game.isFinished) _placementShown = false;
    final messages = <String>[];
    if (previous != null) {
      if (widget.playerId != null &&
          !game.resultsHidden &&
          !game.showFinalReview &&
          game.round.status == RoundStatus.revealed &&
          (previous.round.status != RoundStatus.revealed ||
              previous.round.question?.id != game.round.question?.id)) {
        messages.add(roundFeedback(game, widget.playerId!, context: context));
      }
      if (widget.playerId != null &&
          game.round.question?.id == previous.round.question?.id &&
          game.round.shownHintCount > previous.round.shownHintCount) {
        messages.add(context.tr('Neuer Tipp!'));
      }
      // On a player's device the message would lie over the buzzer or the
      // answers; who is there stands in the list of players.
      final answering =
          widget.playerId != null &&
          game.round.status == RoundStatus.acceptingAnswers;
      for (final player in game.players.values) {
        if (answering) break;
        final wasConnected = previous.players[player.id]?.isConnected ?? false;
        if (player.isConnected != wasConnected) {
          messages.add(
            context.tr(
              player.isConnected ? '{0} verbunden.' : '{0} getrennt.',
              [player.name],
            ),
          );
        }
      }
      // A renamed team is announced to its members and the host (#78).
      final myTeam = game.players[widget.playerId]?.teamId;
      // Another team, e.g. after a draw (#166).
      if (previous.players[widget.playerId] case final before?
          when myTeam != null && before.teamId != myTeam) {
        if (game.teams[myTeam] case final team?) {
          messages.add(context.tr('Du bist jetzt in Team „{0}“.', [team.name]));
        }
      }
      for (final team in game.teams.values) {
        final before = previous.teams[team.id]?.name;
        if (before == null || before == team.name) continue;
        if (widget.playerId != null && team.id != myTeam) continue;
        messages.add(
          context.tr('Team „{0}“ heißt jetzt „{1}“.', [before, team.name]),
        );
      }
      if (game.allAnswersRevision > previous.allAnswersRevision) {
        messages.add(
          context.tr("Alle Spieler / teilnehmenden Teams haben geantwortet."),
        );
      }
    }
    final me = game.players[widget.playerId];
    final showPlacement = game.isFinished && me != null && !_placementShown;
    if (showPlacement) _placementShown = true;
    if (messages.isEmpty && !showPlacement) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      for (final message in messages) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(message)));
      }
      if (showPlacement) {
        final teamCompetition = game.mode is TeamMode && me.teamId != null;
        final scores = teamCompetition ? game.teamScores : game.scores.byPlayer;
        final myScore = scores[teamCompetition ? me.teamId : me.id] ?? 0;
        final place =
            1 +
            (teamCompetition
                ? scores.keys
                      .where((id) => compareTeams(game, id, me.teamId!) < 0)
                      .length
                : scores.values.where((score) => score > myScore).length);
        _showPlacement(
          PointerInterceptor(
            child: AlertDialog(
              title: Text(context.tr("Quiz beendet")),
              content: Text(
                context.tr("{0} Platz {1} mit {2} {3}!", [
                  teamCompetition
                      ? context.tr("Dein Team erreicht")
                      : context.tr("Du erreichst"),
                  place,
                  myScore,
                  game.poker == null
                      ? context.tr("Punkten")
                      : context.tr("Chips"),
                ]),
              ),
              actions: [
                TextButton(
                  onPressed: () => _closePlacement(),
                  child: Text(context.tr("OK")),
                ),
              ],
            ),
          ),
        );
      }
    });
  }

  Route<void>? _placementRoute;
  Timer? _placementTimer;

  @override
  void dispose() {
    _placementTimer?.cancel();
    super.dispose();
  }

  /// How long the placement stays before it fades out by itself.
  static const placementDuration = Duration(seconds: 8);

  /// Shows the placement above the final page and lets it fade out slowly.
  void _showPlacement(Widget dialog) {
    final navigator = Navigator.of(context);
    final route = RawDialogRoute<void>(
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Theme.of(context).colorScheme.scrim.withValues(alpha: 0.4),
      transitionDuration: const Duration(milliseconds: 1500),
      pageBuilder: (_, _, _) => dialog,
      transitionBuilder: (_, animation, _, child) => FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: Curves.easeInOut),
        child: child,
      ),
    );
    _placementRoute = route;
    navigator.push(route).whenComplete(() {
      if (_placementRoute == route) _placementRoute = null;
    });
    _placementTimer?.cancel();
    _placementTimer = Timer(placementDuration, () {
      if (_placementRoute == route) _closePlacement();
    });
  }

  void _closePlacement() {
    final route = _placementRoute;
    if (route == null || !route.isActive) return;
    _placementRoute = null;
    final navigator = route.navigator!;
    if (route.isCurrent) {
      navigator.pop();
    } else {
      navigator.removeRoute(route);
    }
  }

  @override
  Widget build(BuildContext context) => widget.game?.recoveryPaused != true
      ? widget.child
      : Column(
          children: [
            Material(
              color: Theme.of(context).colorScheme.tertiaryContainer,
              textStyle: TextStyle(
                color: Theme.of(context).colorScheme.onTertiaryContainer,
              ),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  context.tr(
                    'Game paused for recovery. Reconnect participants before continuing. Media stays paused.',
                  ),
                ),
              ),
            ),
            if (widget.playerId != null)
              Padding(
                padding: const EdgeInsets.all(8),
                child: SelectableText(
                  context.tr('Rejoin verification ID: {0}', [widget.playerId]),
                ),
              ),
            Expanded(child: widget.child),
          ],
        );
}

/// How the round on stage went for [playerId] (with teams: for the team):
/// the best accuracy between 0 and 1, or `null` without an answer or
/// question. The same judgement as the words of [roundFeedback].
double? roundAccuracy(GameState game, String playerId) {
  final (:answered, :accuracy, ids: _) = _roundResult(game, playerId);
  return answered ? accuracy : null;
}

({bool answered, double accuracy, Set<String> ids}) _roundResult(
  GameState game,
  String playerId,
) {
  final question = game.round.question;
  final teamId = game.players[playerId]?.teamId;
  final teamMode = game.mode is TeamMode || game.poker != null;
  final ids = teamMode && teamId != null
      ? game.players.values
            .where((p) => p.teamId == teamId)
            .map((p) => p.id)
            .toSet()
      : {playerId};
  final answers = game.round.answers.values.where(
    (a) => ids.contains(a.playerId),
  );
  final verdicts = game.round.buzzerVerdicts.entries.where(
    (v) => ids.contains(v.key),
  );
  final missed = game.jeopardy?.missedId;
  final accuracy = question is BuzzerQuestion
      ? (verdicts.any((v) => v.value == 1) ? 1.0 : 0.0)
      : answers.fold<double>(0, (best, answer) {
          final value = game.round.accuracyFor(answer) ?? 0;
          return value > best ? value : best;
        });
  return (
    answered:
        answers.isNotEmpty ||
        verdicts.isNotEmpty ||
        // The wrong answer that opened the steal round.
        (missed != null && missed == (teamMode ? teamId : playerId)),
    accuracy: accuracy,
    ids: ids,
  );
}

String roundFeedback(GameState game, String playerId, {BuildContext? context}) {
  final question = game.round.question;
  if (question == null) return '';
  final teamId = game.players[playerId]?.teamId;
  final (:answered, :accuracy, :ids) = _roundResult(game, playerId);
  final poker = game.poker;
  final points = poker != null
      ? (poker.wagers[teamId] ?? 0) * (accuracy == 1 ? 1 : -1)
      : game.scores.history
            .where(
              (event) =>
                  event.questionId == question.id &&
                  ids.contains(event.playerId),
            )
            .fold<int>(0, (sum, event) => sum + event.points);
  final snowflake = game.round.snowflake != null;
  final verdict = !answered
      ? 'Keine Antwort'
      : accuracy == 1
      ? (snowflake ? 'Seltenste Antwort!' : 'Richtig!')
      : accuracy > 0
      ? (snowflake ? 'Ziemlich selten' : 'Teilweise richtig')
      : (snowflake ? 'Zu viele hatten dieselbe Antwort' : 'Leider falsch');
  final template = poker == null ? '{0} · {1} Punkte' : '{0} · {1} Chips';
  final arguments = [
    context?.tr(verdict) ?? verdict,
    '${points > 0 ? '+' : ''}$points',
  ];
  final result =
      context?.tr(template, arguments) ??
      AppLocalizations.formatMessage(template, arguments);
  final practice = poker != null && (poker.wagers[teamId] ?? 0) == 0;
  return '$result${practice ? ' · ${context?.tr("Ohne Einsatz: keine Wertung") ?? "Ohne Einsatz: keine Wertung"}' : ''}';
}
