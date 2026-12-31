/// Player setting: whether this device shows the TV view beside the own
/// controls. Every device decides for itself.
library;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The choice of this device, stored per device.
class StageSettings {
  /// Creates the settings; [initial] fixes the choice without reading the
  /// stored one (tests).
  StageSettings({bool? initial}) {
    if (initial != null) {
      choice.value = initial;
      _loaded = true;
    }
  }

  /// The setting of this app.
  static StageSettings instance = StageSettings();

  /// Replaces [instance] (tests).
  @visibleForTesting
  static void useSettings(StageSettings settings) => instance = settings;

  static const _key = 'quizmo.player.own-stage';

  late final _preferences = SharedPreferencesAsync();

  /// What the player chose; `null` as long as nobody did.
  final choice = ValueNotifier<bool?>(null);

  /// Whether the view is shown where it fits. Without a choice it is on at a
  /// computer; whoever holds a phone or tablet mostly sits before a TV.
  bool get visible =>
      choice.value ??
      switch (defaultTargetPlatform) {
        TargetPlatform.windows ||
        TargetPlatform.macOS ||
        TargetPlatform.linux => true,
        TargetPlatform.android ||
        TargetPlatform.iOS ||
        TargetPlatform.fuchsia => false,
      };

  bool _loaded = false;

  /// Reads the stored choice once.
  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      choice.value = await _preferences.getBool(_key) ?? choice.value;
    } on Object {
      // Unknown: the default applies.
    }
  }

  /// Stores [value] and applies it at once.
  Future<void> save(bool value) async {
    choice.value = value;
    _loaded = true;
    try {
      await _preferences.setBool(_key, value);
    } on Object {
      // The choice holds until the app restarts.
    }
  }
}
