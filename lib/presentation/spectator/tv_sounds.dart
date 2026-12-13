/// The short sounds of the TV: question start, the last seconds of the answer
/// clock, reveal, first buzz and the winner (`core/models/tv_sounds.dart`
/// decides, this file only plays).
///
/// Sounds are an extra: whatever goes wrong (the browser blocks playback, an
/// asset is missing, the device has no audio output) is swallowed silently.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:just_audio/just_audio.dart';

import '../../core/models/models.dart';
import '../common/hint_views.dart';
import '../common/media_playback.dart';
import '../common/media_volume.dart';
import '../common/reveal_media.dart';
import '../common/round_countdown.dart';
import 'spectator_session_cubit.dart';

/// Plays the stings of one TV. Widget tests replace it with a fake, because
/// they have no audio plugin.
abstract interface class TvSoundPlayer {
  /// Plays [sting] from its start with [volume] (0–1). Must never throw.
  Future<void> play(TvSting sting, double volume);

  /// Releases every player.
  Future<void> dispose();
}

/// The asset of [sting].
String tvStingAsset(TvSting sting) => 'assets/sounds/${sting.name}.wav';

/// [TvSoundPlayer] on just_audio: one player per sting, created with the
/// first use and kept loaded, so a tick starts without a delay.
class JustAudioTvSoundPlayer implements TvSoundPlayer {
  final _players = <TvSting, Future<AudioPlayer?>>{};
  bool _disposed = false;

  Future<AudioPlayer?> _load(TvSting sting) async {
    AudioPlayer? player;
    try {
      player = AudioPlayer();
      await player
          .setAsset(tvStingAsset(sting))
          .timeout(const Duration(seconds: 10));
      return player;
    } on Object {
      // No asset, no plugin or no audio device: this sting stays silent.
      try {
        await player?.dispose();
      } on Object {
        /* Nothing to release. */
      }
      return null;
    }
  }

  @override
  Future<void> play(TvSting sting, double volume) async {
    if (_disposed) return;
    try {
      final player = await (_players[sting] ??= _load(sting));
      if (player == null || _disposed) return;
      await player.setVolume(volume.clamp(0.0, 1.0));
      await player.seek(Duration.zero);
      // Completes when the sound ends; a start the browser refuses (no key
      // was pressed on the TV yet) is not worth a message.
      unawaited(player.play().catchError((Object _) {}));
    } on Object {
      /* Sounds are optional. */
    }
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    final players = _players.values.toList();
    _players.clear();
    for (final loading in players) {
      try {
        await (await loading)?.dispose();
      } on Object {
        /* Already gone. */
      }
    }
  }
}

/// Plays the sounds of a Meme-Party style (`memeSting`), by asset.
abstract interface class MemeSoundPlayer {
  /// Plays [asset] from its start with [volume] (0–1). Must never throw.
  Future<void> play(String asset, double volume);

  /// Releases every player.
  Future<void> dispose();
}

/// [MemeSoundPlayer] on just_audio: one player per asset, loaded with the
/// first use. A party only ever uses the few sounds of its styles.
class JustAudioMemeSoundPlayer implements MemeSoundPlayer {
  final _players = <String, Future<AudioPlayer?>>{};
  bool _disposed = false;

  Future<AudioPlayer?> _load(String asset) async {
    AudioPlayer? player;
    try {
      player = AudioPlayer();
      await player.setAsset(asset).timeout(const Duration(seconds: 10));
      return player;
    } on Object {
      try {
        await player?.dispose();
      } on Object {
        /* Nothing to release. */
      }
      return null;
    }
  }

  @override
  Future<void> play(String asset, double volume) async {
    if (_disposed) return;
    try {
      final player = await (_players[asset] ??= _load(asset));
      if (player == null || _disposed) return;
      await player.setVolume(volume.clamp(0.0, 1.0));
      await player.seek(Duration.zero);
      unawaited(player.play().catchError((Object _) {}));
    } on Object {
      /* Sounds are optional. */
    }
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    final players = _players.values.toList();
    _players.clear();
    for (final loading in players) {
      try {
        await (await loading)?.dispose();
      } on Object {
        /* Already gone. */
      }
    }
  }
}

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

/// Listens to the snapshots of a connected TV and plays the [TvSting] of
/// each moment with the TV's [MediaVolume]. Only around the real `TvScreen`
/// of `TvPage`: the still TV preview of the host has no sound.
class TvSounds extends StatefulWidget {
  const TvSounds({
    required this.state,
    required this.child,
    this.player,
    this.memePlayer,
    this.now = DateTime.now,
    super.key,
  });

  /// Plays the sounds of a Meme-Party. Without one the just_audio player is
  /// used, unless [player] is replaced (tests): then the party is silent.
  final MemeSoundPlayer? memePlayer;

  /// The state of the TV with its latest guest snapshot.
  final SpectatorSessionState state;

  final Widget child;

  /// Replaces the just_audio player (tests).
  final TvSoundPlayer? player;

  /// The local clock (tests).
  final DateTime Function() now;

  @override
  State<TvSounds> createState() => _TvSoundsState();
}

class _TvSoundsState extends State<TvSounds> {
  final _cues = TvStingCues();
  late final TvSoundPlayer _player = widget.player ?? JustAudioTvSoundPlayer();
  late final MemeSoundPlayer? _memePlayer =
      widget.memePlayer ??
      (widget.player == null ? JustAudioMemeSoundPlayer() : null);
  GameState? _seen;
  Timer? _ticker;
  MediaVolume? _volume;
  bool _still = false;

  @override
  void initState() {
    super.initState();
    _follow();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _volume = MediaVolumeScope.of(context);
    _still = StillMedia.of(context);
  }

  @override
  void didUpdateWidget(TvSounds oldWidget) {
    super.didUpdateWidget(oldWidget);
    _follow();
  }

  void _follow() {
    final state = widget.state;
    final game = state.game;
    if (game == null) return;
    if (identical(game, _seen)) {
      // The last snapshot is kept while the TV reconnects; what follows the
      // gap only tells where the game stands.
      if (!state.isConnected) _cues.reset();
      return;
    }
    _seen = game;
    final before = _cues.last;
    final sting = _cues.snapshot(game);
    _play(sting);
    // A Meme-Party sounds like its style; a sting of the show goes first.
    if (sting == null) _playMeme(memeSting(before, game));
    _watchClock();
  }

  Duration? _remaining() {
    final game = _cues.last;
    return game == null
        ? null
        : remainingAnswerTime(game, widget.state.hostNowMicros(widget.now()));
  }

  /// Ticks only run while an answer clock does.
  void _watchClock() {
    if (_cues.clock(_remaining()) case final sting?) _play(sting);
    if (_remaining() == null) {
      _ticker?.cancel();
      _ticker = null;
      return;
    }
    _ticker ??= Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (mounted) _watchClock();
    });
  }

  void _play(TvSting? sting) {
    if (sting == null || _still) return;
    final game = _cues.last;
    if (game != null && sting != TvSting.winner && tvPlaysMedia(game)) return;
    final volume = _volume?.effective ?? 1.0;
    if (volume <= 0) return;
    try {
      unawaited(_player.play(sting, volume).catchError((Object _) {}));
    } on Object {
      /* Sounds are optional. */
    }
  }

  void _playMeme((LookStyle, MemeSting)? sound) {
    final player = _memePlayer;
    if (sound == null || player == null || _still) return;
    final volume = _volume?.effective ?? 1.0;
    if (volume <= 0) return;
    try {
      unawaited(
        player
            .play(memeStingAsset(sound.$1, sound.$2), volume)
            .catchError((Object _) {}),
      );
    } on Object {
      /* Sounds are optional. */
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    try {
      unawaited(_player.dispose().catchError((Object _) {}));
      unawaited(_memePlayer?.dispose().catchError((Object _) {}));
    } on Object {
      /* Nothing to release. */
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
