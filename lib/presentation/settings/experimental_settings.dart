/// Experimental switches (#211): meme pictures from the LAN host and their
/// disk cache on the guest devices. Per device, never part of a quiz.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';

/// One stored on/off switch with its default.
class ExperimentalSwitchStore {
  /// Creates the store for [key].
  ExperimentalSwitchStore(this.key, {required this.byDefault});

  /// The preference key.
  final String key;

  /// The value while nothing is stored.
  final bool byDefault;

  late final _preferences = SharedPreferencesAsync();

  /// The value as last known (after [load]).
  late final ValueNotifier<bool> value = ValueNotifier(byDefault);

  /// Reads the stored value; the default when it cannot be read.
  Future<bool> load() async {
    try {
      value.value = await _preferences.getBool(key) ?? byDefault;
    } on Object {
      value.value = byDefault;
    }
    return value.value;
  }

  /// Stores [on].
  Future<void> save(bool on) async {
    value.value = on;
    await _preferences.setBool(key, on);
  }
}

/// The host sends meme pictures to devices without the sets (host device;
/// read when a room opens; off by default).
class MemeStreamingSettings {
  MemeStreamingSettings._();

  /// The store of this app.
  static ExperimentalSwitchStore instance = ExperimentalSwitchStore(
    'quizmo.experimental.meme-streaming',
    byDefault: false,
  );

  /// Replaces [instance] (tests).
  @visibleForTesting
  static void useStore(ExperimentalSwitchStore store) => instance = store;
}

/// Rooms on a Quizmo server are encrypted end to end (#228; host device; read
/// when a room opens; off by default).
class EncryptedRoomSettings {
  EncryptedRoomSettings._();

  /// The store of this app.
  static ExperimentalSwitchStore instance = ExperimentalSwitchStore(
    'quizmo.experimental.encrypted-rooms',
    byDefault: false,
  );

  /// Replaces [instance] (tests).
  @visibleForTesting
  static void useStore(ExperimentalSwitchStore store) => instance = store;
}

/// Pictures from the host are kept on this device's disk until the party
/// ends (every device; on by default; only matters while a host streams).
class MemePictureCacheSettings {
  MemePictureCacheSettings._();

  /// The store of this app.
  static ExperimentalSwitchStore instance = ExperimentalSwitchStore(
    'quizmo.experimental.meme-picture-cache',
    byDefault: true,
  );

  /// Replaces [instance] (tests).
  @visibleForTesting
  static void useStore(ExperimentalSwitchStore store) => instance = store;
}

/// The section's switches; [host] shows the host's switch too.
class ExperimentalSettings extends StatefulWidget {
  /// Creates the switches.
  const ExperimentalSettings({
    required this.host,
    this.internetHost = false,
    super.key,
  });

  /// Whether this device can host a room on a Quizmo server.
  final bool internetHost;

  /// Whether this device can host a room in the LAN (not a browser).
  final bool host;

  @override
  State<ExperimentalSettings> createState() => _ExperimentalSettingsState();
}

class _ExperimentalSettingsState extends State<ExperimentalSettings> {
  late final Future<void> _load = Future.wait([
    MemeStreamingSettings.instance.load(),
    EncryptedRoomSettings.instance.load(),
    MemePictureCacheSettings.instance.load(),
  ]);

  @override
  Widget build(BuildContext context) => FutureBuilder<void>(
    future: _load,
    builder: (context, snapshot) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: QuizmoSpace.sm),
          child: Text(
            context.tr(
              'Neu und noch in Erprobung. Wenn etwas nicht klappt, schalte es wieder aus.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        if (widget.host)
          _Switch(
            key: const ValueKey('experimental-meme-streaming'),
            store: MemeStreamingSettings.instance,
            title: context.tr('Meme-Bilder im WLAN streamen'),
            subtitle: context.tr(
              'Als Spielleitung im WLAN: Geräte ohne die Meme-Sets spielen trotzdem mit. Sie laden die Bilder einzeln von diesem Gerät, kurz bevor sie gebraucht werden. Gilt ab dem nächsten geöffneten Raum.',
            ),
          ),
        if (widget.internetHost)
          _Switch(
            key: const ValueKey('experimental-encrypted-rooms'),
            store: EncryptedRoomSettings.instance,
            title: context.tr('Internet-Räume verschlüsseln'),
            subtitle: context.tr(
              'Als Spielleitung auf einem Server: Spiel, Bilder und Töne sind Ende-zu-Ende verschlüsselt, der Server kann nichts davon lesen. Mitspieler brauchen dafür zusätzlich zum Link den Raum-Code. In der Meme-Party spielen auch Geräte ohne die Sets mit. Gilt ab dem nächsten geöffneten Raum, nie im WLAN.',
            ),
          ),
        _Switch(
          key: const ValueKey('experimental-meme-cache'),
          store: MemePictureCacheSettings.instance,
          title: context.tr('Meme-Bilder zwischenspeichern'),
          subtitle: context.tr(
            'Bilder von der Spielleitung bleiben bis zum Ende der Party auf diesem Gerät gespeichert, auch wenn die Seite neu lädt. Aus: nur im Arbeitsspeicher.',
          ),
        ),
      ],
    ),
  );
}

class _Switch extends StatelessWidget {
  const _Switch({
    required this.store,
    required this.title,
    required this.subtitle,
    super.key,
  });

  final ExperimentalSwitchStore store;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: store.value,
    builder: (context, on, _) => SwitchListTile(
      contentPadding: EdgeInsets.zero,
      value: on,
      onChanged: (value) => unawaited(store.save(value)),
      title: Text(title),
      subtitle: Text(subtitle),
    ),
  );
}
