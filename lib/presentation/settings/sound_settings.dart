/// Device setting: play the short sounds of the game on this device.
/// On by default; every device decides for itself.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/app_localizations.dart';

class SoundSettings {
  /// Creates the settings; [initial] fixes the choice without reading the
  /// stored one (tests).
  SoundSettings({bool? initial}) {
    if (initial != null) {
      enabled.value = initial;
      _loaded = true;
    }
  }

  static SoundSettings instance = SoundSettings();

  @visibleForTesting
  static void useSettings(SoundSettings settings) => instance = settings;

  static const _key = 'quizmo.sounds';

  late final _preferences = SharedPreferencesAsync();

  /// Whether this device plays the sounds of the game.
  final enabled = ValueNotifier<bool>(true);

  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      enabled.value = await _preferences.getBool(_key) ?? true;
    } on Object {
      // Unknown: the sounds stay on.
    }
  }

  Future<void> save(bool value) async {
    _loaded = true;
    enabled.value = value;
    try {
      await _preferences.setBool(_key, value);
    } on Object {
      // The choice holds until the app restarts.
    }
  }
}

/// The switch in the settings.
class SoundSwitch extends StatefulWidget {
  const SoundSwitch({super.key});

  @override
  State<SoundSwitch> createState() => _SoundSwitchState();
}

class _SoundSwitchState extends State<SoundSwitch> {
  final settings = SoundSettings.instance;

  @override
  void initState() {
    super.initState();
    unawaited(settings.load());
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: settings.enabled,
    builder: (context, enabled, _) => SwitchListTile(
      key: const ValueKey('settings-sounds'),
      contentPadding: EdgeInsets.zero,
      secondary: Icon(enabled ? Icons.volume_up : Icons.volume_off),
      value: enabled,
      onChanged: settings.save,
      title: Text(context.tr('Töne auf diesem Gerät')),
      subtitle: Text(
        context.tr(
          'Kurze Töne bei Fragestart, Countdown, Auflösung, Buzzer und Sieg. Musik und Videos der Fragen sind davon nicht betroffen.',
        ),
      ),
    ),
  );
}
