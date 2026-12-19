/// Style (#162, outside of a game) and brightness (#188) of the app on this
/// device. Stored per device; the dark circus by default.
library;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/models/models.dart';

/// How bright the app is on this device.
enum AppBrightness {
  dark('Dunkel'),
  light('Hell'),
  system('Wie das System');

  const AppBrightness(this.label);

  /// Message key of the name.
  final String label;

  /// What this means on a device that asks for [platform].
  Brightness resolve(Brightness platform) => switch (this) {
    dark => Brightness.dark,
    light => Brightness.light,
    system => platform,
  };
}

class AppLookSettings {
  /// Creates the settings; with [initialStyle] nothing is read (tests).
  AppLookSettings({
    LookStyle? initialStyle,
    AppBrightness initialBrightness = AppBrightness.dark,
    ColorVision initialVision = ColorVision.off,
  }) {
    if (initialStyle != null) {
      style.value = initialStyle;
      brightness.value = initialBrightness;
      vision.value = initialVision;
      _loaded = true;
    }
  }

  static AppLookSettings instance = AppLookSettings();

  @visibleForTesting
  static void useSettings(AppLookSettings settings) => instance = settings;

  static const _styleKey = 'quizmo.device.app-style';
  static const _brightnessKey = 'quizmo.device.brightness';
  static const _visionKey = 'quizmo.device.color-vision';

  late final _preferences = SharedPreferencesAsync();

  /// The style of menus, libraries, editor, settings and dialogs.
  final style = ValueNotifier<LookStyle>(LookStyle.circus);

  /// Dark, light or like the system, in and outside of a game.
  final brightness = ValueNotifier<AppBrightness>(AppBrightness.dark);

  /// Colour vision mode (#163), in and outside of a game.
  final vision = ValueNotifier<ColorVision>(ColorVision.off);

  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final name = await _preferences.getString(_styleKey);
      style.value =
          LookStyle.values.where((style) => style.name == name).firstOrNull ??
          LookStyle.circus;
      final mode = await _preferences.getString(_brightnessKey);
      brightness.value =
          AppBrightness.values
              .where((value) => value.name == mode)
              .firstOrNull ??
          AppBrightness.dark;
      vision.value = ColorVision.byName(
        await _preferences.getString(_visionKey),
      );
    } on Object {
      // Unknown: the dark circus.
    }
  }

  Future<void> saveBrightness(AppBrightness value) async {
    brightness.value = value;
    try {
      await _preferences.setString(_brightnessKey, value.name);
    } on Object {
      // The choice holds until the app restarts.
    }
  }

  Future<void> saveVision(ColorVision value) async {
    vision.value = value;
    try {
      await _preferences.setString(_visionKey, value.name);
    } on Object {
      // The choice holds until the app restarts.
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
