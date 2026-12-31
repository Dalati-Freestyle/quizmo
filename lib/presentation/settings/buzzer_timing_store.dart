/// The waits around a buzzer on this host device (#236).
library;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/models/buzzer_timing.dart';

/// Stores the [BuzzerTiming] of this device.
///
/// A game and a preview read [timing] when they are created, so a change
/// applies to the next one.
class BuzzerTimingStore {
  /// Creates the store.
  BuzzerTimingStore();

  /// The store of this app.
  static BuzzerTimingStore instance = BuzzerTimingStore();

  /// Replaces [instance] (tests).
  @visibleForTesting
  static void useStore(BuzzerTimingStore store) => instance = store;

  static String _key(BuzzerWait wait) => 'quizmo.host.buzzer-${wait.name}';

  late final _preferences = SharedPreferencesAsync();

  /// The current waits; the defaults until the stored ones are read.
  final timing = ValueNotifier<BuzzerTiming>(BuzzerTiming());

  bool _loaded = false;

  /// Reads the stored waits once.
  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      timing.value = BuzzerTiming({
        for (final wait in BuzzerWait.values)
          wait: ?await _preferences.getInt(_key(wait)),
      });
    } on Object {
      // Unreadable: the defaults apply.
    }
  }

  /// Stores [value] and applies it to the next game. Defaults are not
  /// written, so that better ones of a later version arrive.
  Future<void> save(BuzzerTiming value) async {
    timing.value = value;
    for (final wait in BuzzerWait.values) {
      final millis = value.millisOf(wait);
      await (millis == wait.standard
          ? _preferences.remove(_key(wait))
          : _preferences.setInt(_key(wait), millis));
    }
  }
}
