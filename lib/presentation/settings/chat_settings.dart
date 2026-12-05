/// Player setting: show the chat (#112). Off by default; every device
/// decides for itself.
library;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ChatSettings {
  /// Creates the settings; [initial] fixes the choice without reading the
  /// stored one (tests).
  ChatSettings({bool? initial}) {
    if (initial != null) {
      visible.value = initial;
      _loaded = true;
    }
  }

  static ChatSettings instance = ChatSettings();

  @visibleForTesting
  static void useSettings(ChatSettings settings) => instance = settings;

  static const _key = 'quizmo.player.show-chat';

  late final _preferences = SharedPreferencesAsync();

  /// Whether this device shows the chat; off until switched on.
  final visible = ValueNotifier<bool>(false);

  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      visible.value = await _preferences.getBool(_key) ?? false;
    } on Object {
      // Unknown: the chat stays hidden.
    }
  }

  Future<void> save(bool value) async {
    visible.value = value;
    try {
      await _preferences.setBool(_key, value);
    } on Object {
      // The choice holds until the app restarts.
    }
  }
}
