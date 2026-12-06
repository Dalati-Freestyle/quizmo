part of 'quiz_engine_bloc.dart';

/// Pokerchips betting, jokers and hints.
extension _PokerJokerHintRules on QuizEngineBloc {
  void _onPlacePokerWager(
    PlacePokerWagerEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    final game = state.game;
    final poker = game.poker;
    final teamId = game.players[event.playerId]?.teamId;
    if (poker == null ||
        !poker.betting ||
        teamId == null ||
        !game.teams.containsKey(teamId) ||
        game.round.question == null ||
        !event.addresses(game.round) ||
        !poker.acceptsStakes ||
        !poker.allowsStake(event.wager, poker.availableFor(teamId)) ||
        game.jokers?.playAimedAt(teamId) != null) {
      return;
    }
    emit(
      _publish(
        game.copyWith(
          poker: poker.copyWith(
            chips: {
              ...poker.chips,
              teamId:
                  poker.chips[teamId]! +
                  (poker.wagers[teamId] ?? 0) -
                  event.wager,
            },
            wagers: {...poker.wagers, teamId: event.wager},
          ),
        ),
      ),
    );
  }

  void _onOpenPokerAnswers(
    OpenPokerAnswersEvent event,
    Emitter<QuizEngineState> emit,
  ) {
    final game = state.game;
    final poker = game.poker;
    if (poker == null || !poker.acceptsStakes || game.round.question == null) {
      return;
    }
    // With a minimum stake nobody may sit out: teams that bet too little (or
    // nothing) are raised to the minimum, or all-in when they have less.
    final wagers = {...poker.wagers};
    final chips = {...poker.chips};
    for (final teamId in game.teams.keys) {
      final available = poker.availableFor(teamId);
      final lowest = poker.lowestStakeFor(available);
      if ((wagers[teamId] ?? 0) < lowest &&
          game.jokers?.playAimedAt(teamId) == null) {
        wagers[teamId] = lowest;
        chips[teamId] = available - lowest;
      }
    }
    emit(
      _publish(
        game.copyWith(
          // Teams that bet on the category see the question only now.
          poker: poker.copyWith(
            betting: false,
            wagers: wagers,
            chips: chips,
            questionHidden: false,
            category: null,
            stakesBeforeReveal: false,
          ),
          activeSlide: poker.questionHidden ? null : game.activeSlide,
          round: game.round.copyWith(
            startedAtHostMicros: _now(),
            timerRestartedAtHostMicros: null,
          ),
        ),
        notice: 'Einsätze geschlossen. Antworten sind jetzt offen.',
      ),
    );
  }

  void _onUseJoker(UseJokerEvent event, Emitter<QuizEngineState> emit) {
    final game = state.game;
    final jokers = game.jokers;
    final joker = jokers?.jokerById(event.jokerId);
    final teamId = event.teamId ?? game.players[event.playerId]?.teamId;
    void reject(String notice) => emit(state.copyWith(notice: notice));
    if (jokers == null ||
        joker == null ||
        teamId == null ||
        !game.teams.containsKey(teamId) ||
        game.recoveryPaused ||
        game.round.question == null ||
        game.round.status == RoundStatus.revealed ||
        (event.questionId != null &&
            event.questionId != game.round.question!.id) ||
        (event.roundStartedAt != null &&
            event.roundStartedAt != game.round.startedAtHostMicros)) {
      return reject('Dieser Joker kann gerade nicht gespielt werden.');
    }
    if (jokers.remainingFor(teamId, joker) < 1) {
      return reject('Dieser Joker ist für das Team schon verbraucht.');
    }
    if (jokers.involves(teamId)) {
      return reject(
        'Das Team ist in dieser Frage schon von einem Joker belegt.',
      );
    }
    final target = event.targetTeamId;
    if (joker.needsTarget &&
        (target == null ||
            target == teamId ||
            !game.teams.containsKey(target) ||
            jokers.involves(target))) {
      return reject('Dieses Team kann nicht angegriffen werden.');
    }
    final poker = game.poker;
    // Jokers played before the reveal belong to the category phase, all
    // others to the betting once the question is known. Teams that bet on
    // the category (category slides) play every joker in that phase.
    if (poker != null &&
        (poker.questionHidden
            ? !joker.beforeReveal && !poker.stakesBeforeReveal
            : joker.beforeReveal)) {
      return reject(
        joker.beforeReveal
            ? 'Dieser Joker muss vor dem Aufdecken der Frage gespielt werden.'
            : 'Dieser Joker geht erst, wenn die Frage aufgedeckt ist.',
      );
    }
    switch (joker) {
      case DoublePointsJoker() ||
          ReduceOptionsJoker() ||
          ExtraTimeJoker() ||
          AudienceJoker():
        if (game.answeringJokerProblem(joker, teamId) case final problem?) {
          return reject(problem);
        }
        final round = game.round;
        emit(
          _publish(
            game.copyWith(
              jokers: jokers.withPlay(
                JokerPlay(
                  jokerId: joker.id,
                  teamId: teamId,
                  audience: joker is AudienceJoker
                      ? _audienceOf(game, teamId)
                      : const {},
                  hiddenOptionIds: joker is ReduceOptionsJoker
                      ? round.question!.reducibleOptionIds(
                              '${round.startedAtHostMicros}|$teamId',
                            ) ??
                            const []
                      : const [],
                ),
              ),
            ),
            notice: 'Joker gespielt.',
          ),
        );
      case CreditJoker():
        if (poker == null || !poker.betting || poker.availableFor(teamId) < 1) {
          return reject('Der Kredit-Joker geht nur während der Einsatzphase.');
        }
        emit(
          _publish(
            game.copyWith(
              jokers: jokers.withPlay(
                JokerPlay(jokerId: joker.id, teamId: teamId),
              ),
            ),
            notice: 'Joker gespielt.',
          ),
        );
      case ForcedStakeJoker(:final stake, :final cost):
        if (poker == null ||
            !poker.betting ||
            target == null ||
            poker.availableFor(target) < 1 ||
            (poker.chips[teamId] ?? 0) < cost) {
          return reject(
            'Der Angriffs-Joker geht nur während der Einsatzphase, gegen ein '
            'Team mit Chips und wenn der Angreifer ihn bezahlen kann.',
          );
        }
        final available = poker.availableFor(target);
        final forced = stake < available ? stake : available;
        emit(
          _publish(
            game.copyWith(
              jokers: jokers.withPlay(
                JokerPlay(
                  jokerId: joker.id,
                  teamId: teamId,
                  targetTeamId: target,
                  paidChips: cost,
                ),
              ),
              poker: poker.copyWith(
                chips: {
                  ...poker.chips,
                  teamId: poker.chips[teamId]! - cost,
                  target: available - forced,
                },
                wagers: {...poker.wagers, target: forced},
              ),
            ),
            notice: 'Joker gespielt.',
          ),
        );
    }
  }

  /// How the answers of the other teams given so far are distributed
  /// (anonymous labels → counts), for an [AudienceJoker] of [teamId].
  Map<String, int> _audienceOf(GameState game, String teamId) {
    final round = game.round;
    final question = round.question!;
    final counts = <String, int>{};
    for (final answer in round.answers.values) {
      if (game.players[answer.playerId]?.teamId == teamId) continue;
      if (question.uniquenessKey(answer) == null) continue;
      final label = _audienceLabel(question, answer);
      counts[label] = (counts[label] ?? 0) + 1;
    }
    // Shown even without answers yet, so the team knows the joker worked.
    return counts.isEmpty ? {'–': 0} : counts;
  }

  String _audienceLabel(Question question, AnswerSubmission answer) {
    String label(List<AnswerOption> items, String id) =>
        items.where((item) => item.id == id).firstOrNull?.label ?? id;
    return switch ((question, answer)) {
      (
        MultipleChoiceQuestion(:final options),
        MultipleChoiceAnswer(:final selectedOptionIds),
      ) =>
        [for (final id in selectedOptionIds) label(options, id)].join(', '),
      (_, TrueFalseAnswer(:final value)) => value ? 'Wahr' : 'Falsch',
      (OrderingQuestion(:final items), OrderingAnswer(:final itemIds)) => [
        for (final id in itemIds) label(items, id),
      ].join(' → '),
      (
        MatchingQuestion(:final leftItems, :final rightItems),
        MatchingAnswer(:final pairs),
      ) =>
        [
          for (final entry in pairs.entries)
            '${label(leftItems, entry.key)} → ${label(rightItems, entry.value)}',
        ].join('; '),
      _ => '?',
    };
  }

  /// Whether new poker questions start with the category phase: only when
  /// the quiz has a joker that is played before the reveal.
  bool _announcesCategory(GameState game) =>
      game.poker != null &&
      (game.jokers?.jokers.any((joker) => joker.beforeReveal) ?? false);

  void _onRevokeJoker(RevokeJokerEvent event, Emitter<QuizEngineState> emit) {
    final game = state.game;
    final jokers = game.jokers;
    final play = jokers?.plays
        .where(
          (play) =>
              play.teamId == event.teamId && play.jokerId == event.jokerId,
        )
        .firstOrNull;
    final poker = game.poker;
    if (jokers == null || play == null || !(poker?.betting ?? true)) return;
    // Jokers played while answering stay revocable until the reveal.
    if (poker == null && game.round.status == RoundStatus.revealed) return;
    final chips = {...?poker?.chips};
    final wagers = {...?poker?.wagers};
    chips[play.teamId] = (chips[play.teamId] ?? 0) + play.paidChips;
    if (play.targetTeamId case final target?) {
      // The forced stake goes back; the target bets again freely.
      chips[target] = (chips[target] ?? 0) + (wagers.remove(target) ?? 0);
    }
    emit(
      _publish(
        game.copyWith(
          jokers: jokers.withoutPlay(play),
          poker: poker?.copyWith(chips: chips, wagers: wagers),
        ),
        notice: 'Joker zurückgenommen.',
      ),
    );
  }

  void _onShowHint(ShowHintEvent event, Emitter<QuizEngineState> emit) {
    final game = state.game;
    final round = game.round;
    if (!game.mayChangeHints ||
        round.question?.id != event.questionId ||
        round.shownHintCount != event.shownHints ||
        round.nextHint == null) {
      emit(state.copyWith(notice: 'Gerade kann kein Tipp gezeigt werden.'));
      return;
    }
    emit(
      _publish(
        game.copyWith(
          round: round.copyWith(
            hintTimesMicros: [...round.hintTimesMicros, _now()],
          ),
          // Media paused before belongs to the question, not to the hint.
          tvMediaPaused:
              round.nextHint!.media.any(
                (m) => m is AudioAttachment || m is VideoAttachment,
              )
              ? false
              : null,
        ),
        notice: 'Tipp wird gezeigt.',
      ),
    );
  }

  void _onTakeBackHint(TakeBackHintEvent event, Emitter<QuizEngineState> emit) {
    final game = state.game;
    final round = game.round;
    if (!game.mayTakeBackHint ||
        round.question?.id != event.questionId ||
        round.shownHintCount != event.shownHints) {
      emit(
        state.copyWith(notice: 'Der Tipp kann nicht zurückgenommen werden.'),
      );
      return;
    }
    emit(
      _publish(
        game.copyWith(
          round: round.copyWith(
            hintTimesMicros: round.hintTimesMicros.sublist(
              0,
              round.shownHintCount - 1,
            ),
          ),
        ),
        notice: 'Tipp zurückgenommen.',
      ),
    );
  }

  GameState _settlePoker(GameState game, String teamId, bool correct) {
    final poker = game.poker!;
    if (poker.settledTeamIds.contains(teamId)) return game;
    final payout = pokerSettlement(
      wager: poker.wagers[teamId] ?? 0,
      isCorrect: correct,
      covering: game.jokers?.coveringJoker(teamId),
    );
    final balance = (poker.chips[teamId] ?? 0) + payout;
    return game.copyWith(
      poker: poker.copyWith(
        chips: {...poker.chips, teamId: balance < 0 ? 0 : balance},
        settledTeamIds: {...poker.settledTeamIds, teamId},
      ),
    );
  }

  bool _pokerEveryoneSettled(GameState game) => game.teams.keys
      .where(
        (id) =>
            (game.poker!.wagers[id] ?? 0) > 0 ||
            (game.poker!.chips[id] ?? 0) == 0,
      )
      .every((id) => game.poker!.settledTeamIds.contains(id));
}
