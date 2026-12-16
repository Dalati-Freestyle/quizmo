/// Passes the events of the running game to Home Assistant (#111), from the
/// TV view of the game only. Lives in the real host dashboard, never in the
/// preview.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../core/engine/quiz_engine_bloc.dart';
import '../../core/models/models.dart';
import '../../core/net/home_assistant.dart';
import '../common/round_countdown.dart';
import '../settings/home_assistant_settings.dart';

class HomeAssistantBridge extends StatefulWidget {
  const HomeAssistantBridge({
    required this.engine,
    required this.child,
    this.store,
    this.onError,
    super.key,
  });

  final QuizEngineBloc engine;
  final Widget child;
  final HomeAssistantStore? store;
  final void Function(String message)? onError;

  @override
  State<HomeAssistantBridge> createState() => _HomeAssistantBridgeState();
}

class _HomeAssistantBridgeState extends State<HomeAssistantBridge> {
  HomeAssistantSender? _sender;
  StreamSubscription<QuizEngineState>? _subscription;
  Timer? _clock;
  GameState? _last;
  final Set<int> _marksSent = {};
  int? _markRound;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    final config = await (widget.store ?? HomeAssistantStore()).load();
    if (!mounted || config == null || !config.isUsable) return;
    _sender = HomeAssistantSender(config, onError: widget.onError);
    _last = widget.engine.state.game.redactedForPlayers();
    _subscription = widget.engine.stream.listen((state) {
      final guest = state.game.redactedForPlayers();
      for (final event in quizmoEvents(_last, guest)) {
        _sender?.send(event);
      }
      _last = guest;
    });
    _clock = Timer.periodic(const Duration(milliseconds: 250), (_) => _tick());
  }

  void _tick() {
    final game = _last;
    if (game == null) return;
    final remaining = remainingAnswerTime(game, widget.engine.hostNowMicros);
    final started = game.round.timerStartedAtHostMicros;
    if (remaining == null || started == null) return;
    if (_markRound != started) {
      _markRound = started;
      _marksSent
        ..clear()
        // Marks already passed at the start are not sent.
        ..addAll(quizmoTimeMarks.where((m) => remaining.inSeconds < m));
    }
    for (final mark in quizmoTimeMarks) {
      if (remaining.inMilliseconds <= mark * 1000 && _marksSent.add(mark)) {
        _sender?.send(quizmoTimeEvent(mark));
      }
    }
  }

  @override
  void dispose() {
    _clock?.cancel();
    unawaited(_subscription?.cancel());
    // The room must not stay in the light of a quiz nobody plays any more.
    if (_last case final game? when quizmoGameLeft(game)) {
      unawaited(_sender?.closeWith(quizmoAborted));
    } else {
      _sender?.close();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
