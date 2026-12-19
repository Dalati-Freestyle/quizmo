part of 'quiz_engine_bloc.dart';

/// The reaction game in the lobby (#174).
extension _WarmupRules on QuizEngineBloc {
  void _registerWarmup() {
    on<StartWarmupEvent>((event, emit) {
      final game = state.game;
      if (game.isStarted || game.isFinished || game.recoveryPaused) return;
      final before = game.warmup;
      // Long enough for the snapshot to reach everybody before the signal.
      final wait = 2000 + _memeRandom.nextInt(4000);
      emit(
        _publish(
          game.copyWith(
            warmup: WarmupState(
              run: (before?.run ?? 0) + 1,
              signalAtMicros: _now() + wait * 1000,
              best: before?.best ?? const {},
            ),
          ),
        ),
      );
    });
    on<StopWarmupEvent>((event, emit) {
      if (state.game.warmup == null) return;
      emit(_publish(state.game.copyWith(warmup: null)));
    });
    on<WarmupPressEvent>((event, emit) {
      final game = state.game;
      final warmup = game.warmup;
      if (warmup == null || !game.players.containsKey(event.playerId)) return;
      // A clock that runs ahead cannot press in the future.
      final at = math.min(event.hostTimestampMicros, _now());
      final next = warmup.press(event.playerId, at, synced: event.synced);
      if (next == warmup) return;
      emit(_publish(game.copyWith(warmup: next)));
    });
  }
}
