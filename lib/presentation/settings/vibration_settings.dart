/// Player setting: how strongly "Du bist dran" vibrates (#84).
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/models/vibration_strength.dart';
import '../common/device_vibration.dart';
import '../l10n/app_localizations.dart';

/// The vibration strength of this device, stored per device.
class VibrationSettings {
  VibrationSettings();

  /// The setting of this app.
  static VibrationSettings instance = VibrationSettings();

  /// Replaces [instance] (tests).
  @visibleForTesting
  static void useSettings(VibrationSettings settings) => instance = settings;

  static const _key = 'quizmo.player.vibration';

  late final _preferences = SharedPreferencesAsync();

  /// The current choice; the default until the stored one is read.
  final strength = ValueNotifier<VibrationStrength>(VibrationStrength.fallback);

  bool _loaded = false;

  /// Reads the stored choice once.
  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      strength.value = VibrationStrength.fromName(
        await _preferences.getString(_key),
      );
    } on Object {
      // Unknown: the default applies.
    }
  }

  /// Stores [value] and applies it at once.
  Future<void> save(VibrationStrength value) async {
    strength.value = value;
    try {
      await _preferences.setString(_key, value.name);
    } on Object {
      // Applies until the app restarts.
    }
  }

  /// Vibrates with the stored strength ("Du bist dran", device test).
  Future<VibrationResult> signal() async {
    await load();
    return vibrateDevice(strength.value);
  }
}

/// The message for a failed vibration, or `null` when it worked.
String? vibrationProblem(VibrationResult result) => switch (result) {
  VibrationResult.done => null,
  VibrationResult.blocked => 'Der Browser hat die Vibration blockiert. Tippe einmal auf die Seite und lass sie im Vordergrund.',
  VibrationResult.unavailable => 'Vibration auf diesem Gerät nicht verfügbar.',
};

/// "Vibrationsstärke" with "Testen" in the settings of a player device.
/// Visible but disabled where the device cannot vibrate (iOS).
class VibrationStrengthTile extends StatefulWidget {
  const VibrationStrengthTile({this.support, super.key});

  /// Overrides the detected support (tests).
  final VibrationSupport? support;

  @override
  State<VibrationStrengthTile> createState() => _VibrationStrengthTileState();
}

class _VibrationStrengthTileState extends State<VibrationStrengthTile> {
  final settings = VibrationSettings.instance;
  String? _message;

  @override
  void initState() {
    super.initState();
    unawaited(settings.load());
  }

  Future<void> _test() async {
    final result = await vibrateDevice(settings.strength.value);
    if (!mounted) return;
    setState(
      () => _message = settings.strength.value == VibrationStrength.off
          ? 'Vibration ist ausgeschaltet.'
          : vibrationProblem(result) ?? 'Vibriert dein Gerät?',
    );
  }

  @override
  Widget build(BuildContext context) {
    final support = widget.support ?? vibrationSupport;
    final available = support == VibrationSupport.available;
    return ValueListenableBuilder<VibrationStrength>(
      valueListenable: settings.strength,
      builder: (context, strength, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<VibrationStrength>(
                  key: const ValueKey('vibration-strength'),
                  initialValue: strength,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: context.tr('Vibrationsstärke'),
                    helperText: switch (support) {
                      VibrationSupport.available => context.tr(
                        'Vibriert, wenn du antworten, buzzern oder setzen sollst.',
                      ),
                      VibrationSupport.unavailableOnIos => context.tr(
                        'Auf iOS nicht verfügbar',
                      ),
                      VibrationSupport.unavailable => context.tr(
                        'Auf diesem Gerät nicht verfügbar',
                      ),
                    },
                    helperMaxLines: 2,
                  ),
                  items: [
                    for (final value in VibrationStrength.values)
                      DropdownMenuItem(
                        value: value,
                        child: Text(context.tr(value.labelKey)),
                      ),
                  ],
                  onChanged: available
                      ? (value) {
                          if (value != null) unawaited(settings.save(value));
                        }
                      : null,
                ),
              ),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                key: const ValueKey('vibration-test'),
                onPressed: available ? _test : null,
                icon: const Icon(Icons.vibration),
                label: Text(context.tr('Testen')),
              ),
            ],
          ),
          if (_message case final message?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(context.tr(message)),
            ),
        ],
      ),
    );
  }
}
