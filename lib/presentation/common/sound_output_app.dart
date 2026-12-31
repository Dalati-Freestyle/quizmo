import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import '../diagnostics/device_diagnostics.dart';
import 'sound_output_base.dart';

SoundOutput createSoundOutput() => _AppSoundOutput();

/// One just_audio player per asset, created with the first use and kept
/// loaded, so a tick starts without a delay.
class _AppSoundOutput implements SoundOutput {
  final _players = <String, Future<AudioPlayer?>>{};
  bool _disposed = false;

  @override
  final ValueListenable<bool> locked = ValueNotifier(false);

  Future<AudioPlayer?> _load(String asset) async {
    AudioPlayer? player;
    try {
      // A short sound must not stop the music of the phone or a question's
      // audio, so it takes no audio focus.
      player = AudioPlayer(
        handleInterruptions: false,
        handleAudioSessionActivation: false,
      );
      await player.setAsset(asset).timeout(const Duration(seconds: 10));
      return player;
    } on Object catch (error) {
      logMediaProblem('Sound', error);
      // No asset, no plugin or no audio device: this sound stays silent.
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
      // Completes when the sound ends.
      unawaited(player.play().catchError((Object _) {}));
    } on Object catch (error) {
      logMediaProblem('Sound', error);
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
