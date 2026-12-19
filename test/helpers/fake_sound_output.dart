import 'package:flutter/foundation.dart';
import 'package:quizmo/presentation/common/sound_output_base.dart';

/// Remembers what would have been heard.
class FakeSoundOutput implements SoundOutput {
  final played = <(String, double)>[];
  bool disposed = false;

  /// Like a browser that refuses sound, or a device without audio output.
  bool fails = false;

  /// The file names without folder and ending.
  List<String> get names => [
    for (final (asset, _) in played) asset.split('/').last.split('.').first,
  ];

  @override
  final ValueNotifier<bool> locked = ValueNotifier(false);

  @override
  Future<void> play(String asset, double volume) async {
    played.add((asset, volume));
    if (fails) throw StateError('NotAllowedError: play() failed');
  }

  @override
  Future<void> dispose() async => disposed = true;
}
