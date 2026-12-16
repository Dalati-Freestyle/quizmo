/// The style of the app on this device (#162), outside of a game. Stored per
/// device; the circus by default.
library;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/models/models.dart';

class AppLookSettings {
  /// Creates the settings; with [initialStyle] nothing is read (tests).
  AppLookSettings({LookStyle? initialStyle}) {
    if (initialStyle != null) {
      style.value = initialStyle;
      _loaded = true;
    }
  }

  static AppLookSettings instance = AppLookSettings();

  @visibleForTesting
  static void useSettings(AppLookSettings settings) => instance = settings;

  static const _styleKey = 'quizmo.device.app-style';

  late final _preferences = SharedPreferencesAsync();

  /// The style of menus, libraries, editor, settings and dialogs.
  final style = ValueNotifier<LookStyle>(LookStyle.circus);

  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final name = await _preferences.getString(_styleKey);
      style.value =
          LookStyle.values.where((style) => style.name == name).firstOrNull ??
          LookStyle.circus;
    } on Object {
      // Unknown: the circus.
    }
  }

  Future<void> saveStyle(LookStyle value) async {
    style.value = value;
    try {
      await _preferences.setString(_styleKey, value.name);
    } on Object {
      // The choice holds until the app restarts.
    }
  }
}
