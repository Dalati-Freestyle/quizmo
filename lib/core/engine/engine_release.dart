part of 'quiz_engine_bloc.dart';

/// Opening the buzzer for everybody at the same instant (#231).
extension _ReleaseRules on QuizEngineBloc {
  void _registerRelease() {
    on<BuzzerReadyEvent>((event, emit) {
      final release = state.game.round.release;
      if (release == null ||
          !release.isWaiting ||
          release.run != event.run ||
          !_readyIds.add(event.playerId) ||
          _notReady(state.game).isNotEmpty) {
        return;
      }
      emit(_publish(state.game));
    });
    on<ReleaseBuzzerEvent>((event, emit) {
      final game = state.game;
      final release = game.round.release;
      if (release == null || !release.isWaiting || release.run != event.run) {
        return;
      }
      emit(_publish(_released(game, missing: _notReady(game))));
    });
  }

  /// Players whose device should still report: connected, allowed to press
  /// and known to report. Others never hold up the game.
  Set<String> _notReady(GameState game) => {
    for (final player in game.players.values)
      if (player.isConnected &&
          readyReporters.contains(player.id) &&
          !_readyIds.contains(player.id) &&
          !game.round.lockedOutPlayerIds.contains(player.id) &&
          _rejectParticipant(game.round, player.id, of: game) == null)
        player.id,
  };

  /// Holds a buzzer that opens in the step to [game], whatever opened it (a
  /// question, the end of the bets, the host after a wrong answer, a saved
  /// game), and releases it as soon as every device is ready.
  GameState _withBuzzerRelease(GameState game) {
    if (buzzerLead <= Duration.zero) return game;
    final round = game.round;
    final release = round.release;
    final opens =
        round.question is BuzzerQuestion &&
        round.status.acceptsInput &&
        !(game.poker?.betting ?? false) &&
        !game.recoveryPaused &&
        !round.buzzerAnswerCorrect &&
        round.nextCandidate == null;
    if (!opens) {
      _readyTimer?.cancel();
      return release != null && release.isWaiting && !game.recoveryPaused
          ? game.copyWith(round: round.copyWith(release: null))
          : game;
    }
    final before = state.game;
    final wasOpen =
        before.round.question?.id == round.question?.id &&
        before.round.startedAtHostMicros == round.startedAtHostMicros &&
        before.round.status.acceptsInput &&
        !(before.poker?.betting ?? false) &&
        !before.recoveryPaused;
    var held = game;
    if (!wasOpen) {
      // A saved game keeps the time that was used up already.
      _usedMicros = before.recoveryPaused
          ? round.timerElapsedAt(_now()).inMicroseconds
          : 0;
      _readyIds.clear();
      final run = math.max(_now(), (release?.run ?? 0) + 1);
      held = game.copyWith(
        round: round.copyWith(release: BuzzerRelease(run: run)),
      );
      _readyTimer?.cancel();
      _readyTimer = _createTimer(buzzerReadyTimeout, () {
        if (!isClosed) add(ReleaseBuzzerEvent(run));
      });
    }
    return (held.round.release?.isWaiting ?? false) && _notReady(held).isEmpty
        ? _released(held)
        : held;
  }

  /// Sets the moment the buzzer opens; the time of the question counts from
  /// there.
  GameState _released(GameState game, {Set<String> missing = const {}}) {
    _readyTimer?.cancel();
    final opensAt = _now() + buzzerLead.inMicroseconds;
    return game.copyWith(
      round: game.round.copyWith(
        release: BuzzerRelease(
          run: game.round.release!.run,
          opensAtMicros: opensAt,
          missingPlayerIds: missing,
        ),
        timerRestartedAtHostMicros: opensAt - _usedMicros,
      ),
    );
  }
}
