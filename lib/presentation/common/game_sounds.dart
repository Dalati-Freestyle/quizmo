/// The short sounds of a game on this device: question start, the last seconds
/// of the answer clock, reveal, first buzz, the winner and the moments of a
/// Meme-Party (`core/models/tv_sounds.dart` decides, this file only plays).
///
/// TVs, players and the host all play them; every device can be muted in its
/// settings ([SoundSettings]), the host can switch them off for everybody
/// (`GameState.tvSounds`).
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/engine/quiz_engine_bloc.dart';
import '../../core/models/models.dart';
import '../l10n/app_localizations.dart';
import '../settings/sound_settings.dart';
import 'hint_views.dart';
import 'media_playback.dart';
import 'media_volume.dart';
import 'reveal_media.dart';
import 'round_countdown.dart';
import 'sound_output.dart';

/// The asset of [sting].
String tvStingAsset(TvSting sting) => 'assets/sounds/${sting.name}.wav';

/// Whether audio or video of the stage plays by itself on the TV in [game]
/// (a guest snapshot); a sting then stays away instead of sounding over it.
///
/// Read from the snapshot alone, so it also holds after such a medium ended.
bool tvPlaysMedia(GameState game) {
  if (game.tvMediaPaused || game.isFinished) return false;
  bool plays(Iterable<MediaAttachment> media) => media.any(
    (medium) => medium is AudioAttachment || medium is VideoAttachment,
  );
  final round = game.round;
  final question = round.question;
  if (game.showsSlide || question == null) {
    // A slide, or the category phase of Pokerchips with its category slide.
    return plays(game.activeSlide?.media ?? const []);
  }
  if (game.resultsHidden && game.completedQuestionIds.contains(question.id)) {
    return false;
  }
  final visible = visibleQuestionMedia(
    question,
    round.status,
    questionSide: round.showsQuestionMedia,
  );
  return (visible.question && plays(question.stageMedia)) ||
      (visible.solution && plays(question.solutionMedia)) ||
      (round.status != RoundStatus.revealed &&
          round.shownHints.any(hintPlaysMedia));
}

/// Follows the guest snapshots of one device and plays the sound of each
/// moment, with the volume of a surrounding [MediaVolumeScope] (the TV).
class GameSounds extends StatefulWidget {
  const GameSounds({
    required this.game,
    required this.connected,
    required this.hostNowMicros,
    required this.child,
    this.output,
    super.key,
  });

  /// The latest redacted snapshot.
  final GameState? game;

  /// Whether [game] is live; what a reconnect skipped is not made up for.
  final bool connected;

  /// Now on the host's clock.
  final int Function() hostNowMicros;

  /// Shared with the surrounding view, which disposes it; otherwise the
  /// widget makes its own.
  final SoundOutput? output;

  final Widget child;

  @override
  State<GameSounds> createState() => _GameSoundsState();
}

class _GameSoundsState extends State<GameSounds> {
  final _cues = TvStingCues();
  final _settings = SoundSettings.instance;
  late final SoundOutput _output = widget.output ?? openSoundOutput();
  GameState? _seen;
  Timer? _ticker;
  MediaVolume? _volume;
  MediaBlockReporter? _reporter;
  bool _reported = false;
  bool _still = false;

  @override
  void initState() {
    super.initState();
    unawaited(_settings.load());
    _output.locked.addListener(_reportLock);
    _settings.enabled.addListener(_reportLock);
    _follow();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _volume = MediaVolumeScope.of(context);
    _reporter = MediaBlockReporter.maybeOf(context);
    _still = StillMedia.of(context);
    _reportLock();
  }

  @override
  void didUpdateWidget(GameSounds oldWidget) {
    super.didUpdateWidget(oldWidget);
    _follow();
    _reportLock();
  }

  /// 0 when this device is muted.
  double get _level =>
      _still || !_settings.enabled.value ? 0 : _volume?.effective ?? 1;

  /// Tells the host about a TV whose browser still blocks the sound.
  void _reportLock() {
    final blocked =
        _output.locked.value &&
        _level > 0 &&
        widget.connected &&
        (widget.game?.tvSounds ?? false);
    if (blocked == _reported) return;
    _reported = blocked;
    _reporter?.onChanged(this, blocked);
  }

  void _follow() {
    final game = widget.game;
    if (game == null) return;
    if (identical(game, _seen)) {
      // The last snapshot is kept while the device reconnects; what follows
      // the gap only tells where the game stands.
      if (!widget.connected) _cues.reset();
      return;
    }
    _seen = game;
    final before = _cues.last;
    final sting = _cues.snapshot(game);
    if (sting != null) {
      _playSting(sting);
    } else if (memeSting(before, game) case (final style, final moment)?) {
      // A Meme-Party sounds like its style; a sting of the show goes first.
      _play(memeStingAsset(style, moment));
    }
    _watchClock();
  }

  Duration? _remaining() {
    final game = _cues.last;
    return game == null
        ? null
        : remainingAnswerTime(game, widget.hostNowMicros());
  }

  /// Ticks only run while an answer clock does.
  void _watchClock() {
    final remaining = _remaining();
    if (_cues.clock(remaining) case final sting?) _playSting(sting);
    if (remaining == null) {
      _ticker?.cancel();
      _ticker = null;
      return;
    }
    _ticker ??= Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (mounted) _watchClock();
    });
  }

  void _playSting(TvSting sting) {
    final game = _cues.last;
    // Nobody talks over a song the room is listening to.
    if (game != null && sting != TvSting.winner && tvPlaysMedia(game)) return;
    _play(tvStingAsset(sting));
  }

  void _play(String asset) {
    final volume = _level;
    if (volume <= 0) return;
    try {
      unawaited(_output.play(asset, volume).catchError((Object _) {}));
    } on Object {
      /* Sounds are optional. */
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _output.locked.removeListener(_reportLock);
    _settings.enabled.removeListener(_reportLock);
    if (_reported) _reporter?.onChanged(this, false);
    if (widget.output == null) {
      try {
        unawaited(_output.dispose().catchError((Object _) {}));
      } on Object {
        /* Nothing to release. */
      }
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// [GameSounds] on the host's own device (dashboard and preview), from the
/// same guest snapshot every other device hears.
class HostSounds extends StatelessWidget {
  const HostSounds({required this.engine, required this.child, super.key});

  final QuizEngineBloc engine;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<QuizEngineBloc, QuizEngineState>(
        bloc: engine,
        builder: (context, state) => GameSounds(
          game: state.game.redactedForPlayers(),
          connected: true,
          hostNowMicros: () => engine.hostNowMicros,
          child: child,
        ),
      );
}

/// Says that the browser keeps the page silent and what releases the sound.
class SoundLockedHint extends StatelessWidget {
  const SoundLockedHint({required this.output, super.key});

  final SoundOutput output;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      output.locked,
      SoundSettings.instance.enabled,
    ]),
    builder: (context, _) =>
        !output.locked.value || !SoundSettings.instance.enabled.value
        ? const SizedBox.shrink()
        : Chip(
            key: const ValueKey('sound-locked'),
            avatar: const Icon(Icons.volume_off),
            label: Text(
              context.tr('Für Ton einmal klicken oder eine Taste drücken'),
              style: const TextStyle(fontSize: 22),
            ),
          ),
  );
}
