/// Player settings of the chat (#112): whether it is shown (off by default)
/// and how high its message list is (#134). Every device decides for itself.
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
  static const _heightKey = 'quizmo.player.chat-height';

  /// Height of the message list without a stored choice.
  static const double defaultHeight = 160;

  /// Smallest and largest height of the message list.
  static const double minHeight = 80;
  static const double maxHeight = 600;

  late final _preferences = SharedPreferencesAsync();

  /// Whether this device shows the chat; off until switched on.
  final visible = ValueNotifier<bool>(false);

  /// Height of the message list in logical pixels (#134).
  final height = ValueNotifier<double>(defaultHeight);

  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      visible.value = await _preferences.getBool(_key) ?? false;
      final stored = await _preferences.getDouble(_heightKey);
      if (stored != null) height.value = stored.clamp(minHeight, maxHeight);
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

  /// Stores the height of the message list, within [minHeight]–[maxHeight].
  Future<void> saveHeight(double value) async {
    height.value = value.clamp(minHeight, maxHeight);
    try {
      await _preferences.setDouble(_heightKey, height.value);
    } on Object {
      // The height holds until the app restarts.
    }
  }
}
