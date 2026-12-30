/// The technical log at the host (#227): switch, state of the devices, export.
library;

import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/diagnostics/diagnostics_collector.dart';
import '../../core/diagnostics/diagnostics_export.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import '../quizmaster/host_server_cubit.dart';
import '../settings/experimental_settings.dart' show ExperimentalSwitchStore;
import 'device_diagnostics_tile.dart';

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

/// Switch, state and export for the open lobby. Shows nothing where no host
/// is around (the quiz preview).
class DiagnosticsControls extends StatefulWidget {
  const DiagnosticsControls({this.save = saveDiagnosticsZip, super.key});

  final SaveDiagnostics save;

  /// How long the export waits for devices that still send.
  static const patience = Duration(seconds: 15);

  @override
  State<DiagnosticsControls> createState() => _DiagnosticsControlsState();
}

class _DiagnosticsControlsState extends State<DiagnosticsControls> {
  bool _withNames = false;
  bool _busy = false;

  /// Asks every device and waits until all have answered or gave up.
  Future<void> _collect(DiagnosticsCollector room) async {
    if (!room.enabled) return;
    bool sending() => room.devices.any((device) => device.asked);
    room.collect();
    if (!sending()) return;
    await room.changes
        .firstWhere((_) => !sending())
        .timeout(DiagnosticsControls.patience)
        .then<void>((_) {}, onError: (Object _) {});
  }

  Future<void> _press(DiagnosticsCollector room) async {
    setState(() => _busy = true);
    await _collect(room);
    if (!mounted) return;
    await exportDiagnostics(
      context,
      () => exportRoomDiagnostics(room, withNames: _withNames),
      widget.save,
    );
    if (mounted) setState(() => _busy = false);
  }

  String _state(BuildContext context, DiagnosticsCollector room) {
    final devices = room.devices.where((device) => !device.isHostDevice);
    if (devices.isEmpty) {
      return context.tr('Noch kein anderes Gerät war dabei.');
    }
    final complete = devices.where(
      (device) => device.status == DiagnosticDeviceStatus.complete,
    );
    return context.tr('Protokolle da: {0} von {1} Geräten', [
      complete.length,
      devices.length,
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final room = context.read<HostServerCubit?>()?.diagnostics;
    if (room == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return StreamBuilder<void>(
      stream: room.changes,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.tr('Diagnose-Protokoll'),
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: QuizmoSpace.xs),
          Text(
            context.tr(
              'Jedes Gerät schreibt mit, was technisch passiert: Verbindung, Uhr, Medien und Fehler. Keine Antworten, Chats, Codes oder Bilder. Alles bleibt auf diesem Gerät, bis du es exportierst.',
            ),
            style: muted,
          ),
          SwitchListTile(
            key: const ValueKey('diagnostics-collect'),
            contentPadding: EdgeInsets.zero,
            value: room.enabled,
            onChanged: (on) {
              room.enabled = on;
              unawaited(CollectDiagnosticsSettings.instance.save(on));
            },
            title: Text(context.tr('Protokolle der Geräte einsammeln')),
            subtitle: Text(
              room.enabled
                  ? _state(context, room)
                  : context.tr(
                      'Aus: Der Export enthält nur dieses Gerät und was schon da ist.',
                    ),
            ),
          ),
          SwitchListTile(
            key: const ValueKey('diagnostics-names'),
            contentPadding: EdgeInsets.zero,
            value: _withNames,
            onChanged: (on) => setState(() => _withNames = on),
            title: Text(context.tr('Spielernamen mit exportieren')),
            subtitle: Text(
              context.tr('Aus: Statt der Namen stehen dort nur Nummern.'),
            ),
          ),
          const SizedBox(height: QuizmoSpace.sm),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              key: const ValueKey('diagnostics-export'),
              onPressed: _busy ? null : () => _press(room),
              icon: const Icon(Icons.download_outlined),
              label: Text(
                context.tr(
                  _busy
                      ? 'Protokolle werden eingesammelt …'
                      : 'Diagnose-Protokoll exportieren',
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
