/// The style of this device (#149): "Wie die Spielleitung" (the session's
/// style, default) or a style of its own, for the quiz and the Meme-Party
/// alike. Stored per device; the TV always follows the host.
library;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/models/models.dart';

class LookStyleSettings {
  /// Creates the settings; [initial] fixes the choice without reading the
  /// stored one (tests). `null` follows the host.
  LookStyleSettings({LookStyle? initial, bool fixed = false}) {
    if (fixed || initial != null) {
      choice.value = initial;
      _loaded = true;
    }
  }

  static LookStyleSettings instance = LookStyleSettings();

  @visibleForTesting
  static void useSettings(LookStyleSettings settings) => instance = settings;

  static const _key = 'quizmo.device.look-style';

  late final _preferences = SharedPreferencesAsync();

  /// This device's own style; `null` follows the host.
  final choice = ValueNotifier<LookStyle?>(null);

  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final name = await _preferences.getString(_key);
      choice.value = name == null
          ? null
          : LookStyle.values.where((style) => style.name == name).firstOrNull;
    } on Object {
      // Unknown: follow the host.
    }
  }

  Future<void> save(LookStyle? value) async {
    choice.value = value;
    try {
      if (value == null) {
        await _preferences.remove(_key);
      } else {
        await _preferences.setString(_key, value.name);
      }
    } on Object {
      // The choice holds until the app restarts.
    }
  }

  /// The style this device shows for a session styled [session].
  LookStyle effective(LookStyle session) => choice.value ?? session;
}
