/// The technical log of this device in the settings (#227). Part of the web
/// player: nothing of the host may be imported here.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/diagnostics/diagnostic_log.dart';
import '../../core/diagnostics/diagnostics_export.dart' deferred as zip;
import '../common/save_file.dart';
import '../l10n/app_localizations.dart';
import '../settings/experimental_settings.dart' show ExperimentalSwitchStore;
import 'host_log_store.dart';

/// Saves the bytes of an export; replaced in tests.
typedef SaveDiagnostics = Future<bool> Function(
  Uint8List bytes,
  String dialogTitle,
);

/// Saves an export as a ZIP file.
Future<bool> saveDiagnosticsZip(Uint8List bytes, String dialogTitle) =>
    saveFile(
      'quizmo-diagnose.zip',
      bytes,
      mimeType: 'application/zip',
      dialogTitle: dialogTitle,
    );

/// Saves what [build] makes and tells how it went.
Future<void> exportDiagnostics(
  BuildContext context,
  FutureOr<Uint8List> Function() build,
  SaveDiagnostics save,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final title = context.tr('Diagnose-Protokoll speichern');
  final saved = context.tr('Diagnose-Protokoll gespeichert.');
  final failed = context.tr(
    'Das Diagnose-Protokoll konnte nicht gespeichert werden.',
  );
  try {
    if (await save(await build(), title)) {
      messenger.showSnackBar(SnackBar(content: Text(saved)));
    }
  } on Object {
    messenger.showSnackBar(SnackBar(content: Text(failed)));
  }
}

/// Whether the host collects the logs of the devices (host device; on by
/// default, because a problem is only noticed when it is too late to switch it
/// on).
class CollectDiagnosticsSettings {
  CollectDiagnosticsSettings._();

  static ExperimentalSwitchStore instance = ExperimentalSwitchStore(
    'quizmo.host.collect-diagnostics',
    byDefault: true,
  );

  /// Replaces [instance] (tests).
  @visibleForTesting
  static void useStore(ExperimentalSwitchStore store) => instance = store;
}

/// The switch for it in the settings of a host device: the one in the lobby
/// sits in a section that is hidden at first. Holds for the open lobby, too.
class CollectDiagnosticsSwitch extends StatefulWidget {
  const CollectDiagnosticsSwitch({super.key});

  @override
  State<CollectDiagnosticsSwitch> createState() =>
      _CollectDiagnosticsSwitchState();
}

class _CollectDiagnosticsSwitchState extends State<CollectDiagnosticsSwitch> {
  final _store = CollectDiagnosticsSettings.instance;

  @override
  void initState() {
    super.initState();
    unawaited(_store.load());
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: _store.value,
    builder: (context, on, _) => SwitchListTile(
      key: const ValueKey('settings-diagnostics-collect'),
      contentPadding: EdgeInsets.zero,
      value: on,
      onChanged: (value) => unawaited(_store.save(value)),
      title: Text(context.tr('Protokolle der Geräte einsammeln')),
      subtitle: Text(
        context.tr(
          'Als Spielleitung bekommst du nach dem Spiel die technischen Protokolle aller Geräte und kannst sie im Ergebnisbericht exportieren. Aus: Kein Gerät schickt dir sein Protokoll.',
        ),
      ),
    ),
  );
}

/// Exports the log of this device alone (settings, every device).
class DeviceDiagnosticsTile extends StatelessWidget {
  const DeviceDiagnosticsTile({this.save = saveDiagnosticsZip, super.key});

  final SaveDiagnostics save;

  @override
  Widget build(BuildContext context) => ListTile(
    key: const ValueKey('settings-diagnostics'),
    contentPadding: EdgeInsets.zero,
    leading: const Icon(Icons.monitor_heart_outlined),
    title: Text(context.tr('Diagnose-Protokoll dieses Geräts')),
    subtitle: Text(
      context.tr(
        'Hilft, wenn etwas nicht geklappt hat: Verbindung, Uhr, Medien und Fehler seit dem Start, dazu das letzte Spiel, das du hier geleitet hast. Keine Antworten, Namen, Codes oder Bilder.',
      ),
    ),
    trailing: const Icon(Icons.download_outlined),
    onTap: () => exportDiagnostics(context, () async {
      await zip.loadLibrary();
      return zip.exportDeviceDiagnostics(
        DiagnosticLog.device,
        lastHostedGame: (await HostLogStore.instance.read()).before(
          DiagnosticLog.device,
        ),
      );
    }, save),
  );
}
