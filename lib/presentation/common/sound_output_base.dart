import 'package:flutter/foundation.dart';

/// Replaces the sound of the device (tests have no audio plugin).
@visibleForTesting
SoundOutput Function()? soundOutputOverride;

/// Plays sound assets. Sounds are an extra: nothing here ever throws.
abstract interface class SoundOutput {
  /// Whether the browser keeps this page silent until somebody clicks, taps
  /// or presses a key on it.
  ValueListenable<bool> get locked;

  /// Plays [asset] from its start with [volume] (0–1).
  Future<void> play(String asset, double volume);

  /// Releases every player.
  Future<void> dispose();
}
