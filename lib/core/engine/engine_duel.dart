part of 'quiz_engine_bloc.dart';

/// The duel between presses of the same moment (#234).
extension _DuelRules on QuizEngineBloc {
  void _registerDuel() {
    on<DuelPressEvent>((event, emit) {
      final game = state.game;
      final duel = game.round.duel;
      // A press for an earlier round must not become a false start now.
      if (duel == null ||
          !duel.isPlaying(event.playerId) ||
          duel.signal.signalAtMicros != event.signalAtMicros) {
        return;
      }
      final next = duel.signal.press(
        event.playerId,
        math.min(event.hostTimestampMicros, _now()),
      );
      if (next == duel.signal) return;
      emit(
        _publish(
          game.copyWith(
            round: game.round.copyWith(duel: duel.withSignal(next)),
          ),
        ),
      );
    });
    on<FinishDuelEvent>(_onFinishDuel);
  }

  /// Who pressed at the same moment as the first press, or an empty list when
  /// the floor is clear. Members of one team need no duel.
  List<String> _tiedPresses(GameState game) {
    if (duelWithin <= Duration.zero) return const [];
    final round = game.round;
    final first = round.nextCandidate!;
    if (round.duel?.placed.contains(first.playerId) ?? false) return const [];
    final teams = <String>{};
    final tied = [
      for (final press in round.buzzerQueue)
        if (!round.lockedOutPlayerIds.contains(press.playerId) &&
            press.hostTimestampMicros - first.hostTimestampMicros <
                duelWithin.inMicroseconds &&
            teams.add(
              game.players[press.playerId]?.teamId ??
                  'player ${press.playerId}',
            ))
          press.playerId,
    ];
    return tied.length > 1 ? tied : const [];
  }

  WarmupState _duelSignal(int round) => WarmupState(
    run: round,
    // The first time everybody has to read who is in the duel.
    signalAtMicros:
        _now() +
        ((round == 1 ? 3000 : 2000) + _memeRandom.nextInt(3000)) * 1000,
  );

  void _startDuel(List<String> tied, Emitter<QuizEngineState> emit) {
    final game = state.game;
    emit(
      _publish(
        game.copyWith(
          round: game.round.copyWith(
            // Closed: nobody else can press and the time stands still.
            status: RoundStatus.locked,
            duel: BuzzerDuel(playerIds: tied, signal: _duelSignal(1)),
          ),
        ),
        notice: 'Gleichstand beim Buzzern: Ein Duell entscheidet.',
      ),
    );
  }

  /// Keeps the timer of a running duel in step with [game]: it ends with the
  /// last press, soon after the first one, or with the time of the signal, so
  /// it can never hang. A restored game gives a new signal.
  GameState _withDuel(GameState game) {
    _duelTimer?.cancel();
    var duel = game.round.duel;
    if (duel == null || !duel.isRunning) return game;
    if (game.round.status != RoundStatus.locked ||
        game.round.activePlayerId != null) {
      return game.copyWith(round: game.round.copyWith(duel: null));
    }
    if (game.recoveryPaused) return game;
    if (state.game.recoveryPaused) {
      duel = duel.withSignal(_duelSignal(duel.round));
      game = game.copyWith(round: game.round.copyWith(duel: duel));
    }
    final signal = duel.signal;
    final connected = duel.playerIds
        .where((id) => game.players[id]?.isConnected ?? false)
        .toList();
    final done =
        connected.every(signal.hasPressed) ||
        (signal.times.isEmpty && connected.length < 2);
    final settle = buzzerGraceWindow < const Duration(seconds: 1)
        ? const Duration(seconds: 1)
        : buzzerGraceWindow;
    final open = signal.times.isEmpty
        ? WarmupState.window.inMicroseconds
        : signal.times.values.reduce(math.min);
    final left = done
        ? 0
        : signal.signalAtMicros + open + settle.inMicroseconds - _now();
    final at = signal.signalAtMicros;
    _duelTimer = _createTimer(Duration(microseconds: math.max(0, left)), () {
      if (!isClosed) add(FinishDuelEvent(at));
    });
    return game;
  }

  void _onFinishDuel(FinishDuelEvent event, Emitter<QuizEngineState> emit) {
    final game = state.game;
    final duel = game.round.duel;
    if (duel == null ||
        !duel.isRunning ||
        duel.signal.signalAtMicros != event.signalAtMicros) {
      return;
    }
    final times = duel.signal.times;
    final players = duel.playerIds.where(game.players.containsKey).toList();
    final connected = players
        .where((id) => game.players[id]!.isConnected)
        .toList();
    // Whoever lost the connection loses, also after a good press.
    final byTime =
        (connected.isEmpty ? players : connected)
            .where(times.containsKey)
            .toList()
          ..sort((a, b) => times[a]!.compareTo(times[b]!));
    // Without a valid press nobody is better than the others, except those
    // who are still there.
    final best = byTime.isNotEmpty
        ? byTime
              .where(
                (id) =>
                    times[id]! - times[byTime.first]! <
                    duelWithin.inMicroseconds,
              )
              .toList()
        : connected.isNotEmpty
        ? connected
        : players;
    final placed = [
      ...byTime.where((id) => !best.contains(id)),
      ...players.where((id) => !best.contains(id) && !byTime.contains(id)),
      ...duel.placed.where(game.players.containsKey),
    ];
    if (best.length > 1 &&
        connected.isNotEmpty &&
        duel.round < BuzzerDuel.maxRounds) {
      emit(
        _publish(
          game.copyWith(
            round: game.round.copyWith(
              duel: BuzzerDuel(
                playerIds: best,
                signal: _duelSignal(duel.round + 1),
                placed: placed,
              ),
            ),
          ),
        ),
      );
      return;
    }
    final byLot = best.length > 1;
    if (byLot) best.shuffle(_memeRandom);
    final ranking = [...best, ...placed];
    // The duelists share the places of their presses in the new order.
    final presses = {
      for (final press in game.round.buzzerQueue) press.playerId: press,
    };
    final order = ranking.where(presses.containsKey).iterator;
    final queue = [
      for (final press in game.round.buzzerQueue)
        if (ranking.contains(press.playerId) && order.moveNext())
          presses[order.current]!
        else
          press,
    ];
    final decided = game.round.copyWith(
      buzzerQueue: queue,
      duel: ranking.isEmpty
          ? null
          : BuzzerDuel(
              playerIds: duel.playerIds,
              signal: duel.signal,
              placed: ranking,
              winnerId: ranking.first,
              byLot: byLot,
            ),
    );
    _giveFloor(game.copyWith(round: decided), emit);
  }

  /// Earlier presses first; whoever met in a duel stays in its order.
  int _comparePresses(BuzzerDuel? duel, BuzzerPress a, BuzzerPress b) {
    if (duel != null && !duel.isRunning) {
      final first = duel.placed.indexOf(a.playerId);
      final second = duel.placed.indexOf(b.playerId);
      if (first >= 0 && second >= 0) return first.compareTo(second);
    }
    return a.hostTimestampMicros.compareTo(b.hostTimestampMicros);
  }
}
