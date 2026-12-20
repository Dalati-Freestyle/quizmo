/// Player setting: show the reactions of everybody on this device (#131).
/// On by default; every device decides for itself.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/app_localizations.dart';

class ReactionSettings {
  /// Creates the settings; [initial] fixes the choice without reading the
  /// stored one (tests).
  ReactionSettings({bool? initial}) {
    if (initial != null) {
      visible.value = initial;
      _loaded = true;
    }
  }

  static ReactionSettings instance = ReactionSettings();

  @visibleForTesting
  static void useSettings(ReactionSettings settings) => instance = settings;

  static const _key = 'quizmo.player.show-reactions';

  late final _preferences = SharedPreferencesAsync();

  /// Whether this device shows the reactions of the others.
  final visible = ValueNotifier<bool>(true);

  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      visible.value = await _preferences.getBool(_key) ?? true;
    } on Object {
      // Unknown: reactions stay visible.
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

/// The switch in the player settings.
class ReactionDisplaySwitch extends StatefulWidget {
  const ReactionDisplaySwitch({super.key});

  @override
  State<ReactionDisplaySwitch> createState() => _ReactionDisplaySwitchState();
}

class _ReactionDisplaySwitchState extends State<ReactionDisplaySwitch> {
  final settings = ReactionSettings.instance;

  @override
  void initState() {
    super.initState();
    unawaited(settings.load());
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: settings.visible,
    builder: (context, visible, _) => SwitchListTile(
      key: const ValueKey('settings-show-reactions'),
      contentPadding: EdgeInsets.zero,
      secondary: const Icon(Icons.emoji_emotions_outlined),
      value: visible,
      onChanged: settings.save,
      title: Text(context.tr('Reaktionen der anderen zeigen')),
      subtitle: Text(
        context.tr(
          'Emojis steigen klein am Rand auf, nie über Eingabefeldern. Bei reduzierter Bewegung nur als Zähler.',
        ),
      ),
    ),
  );
}
