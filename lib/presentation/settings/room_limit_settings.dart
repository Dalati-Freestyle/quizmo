/// Host setting: how many devices one room serves (#152).
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/models/room_limits.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';

/// Stores the room size of this host device.
///
/// Per device, not part of a quiz: what a room carries depends on the device
/// that hosts it.
class RoomLimitSettingsStore {
  /// Creates the store.
  RoomLimitSettingsStore();

  /// The store of this app.
  static RoomLimitSettingsStore instance = RoomLimitSettingsStore();

  /// Replaces [instance] (tests).
  @visibleForTesting
  static void useStore(RoomLimitSettingsStore store) => instance = store;

  static const _devicesKey = 'quizmo.host.room-devices';
  static const _reservedKey = 'quizmo.host.room-reserved-screens';

  late final _preferences = SharedPreferencesAsync();

  /// The stored size; the default when nothing (or nothing valid) is stored
  /// or the storage cannot be read.
  Future<RoomLimits> load() async {
    try {
      return limitsFrom(
        devices: await _preferences.getInt(_devicesKey),
        reservedScreens: await _preferences.getInt(_reservedKey),
      );
    } on Object {
      return const RoomLimits();
    }
  }

  /// Stored numbers as valid limits: out-of-range values fall back to the
  /// default size and the usual reserve, never to a broken room.
  static RoomLimits limitsFrom({int? devices, int? reservedScreens}) {
    final total =
        devices == null ||
            devices < RoomLimits.minDevices ||
            devices > RoomLimits.maxDevices
        ? RoomLimits.defaultDevices
        : devices;
    return RoomLimits.clamped(
      devices: total,
      reservedScreens: reservedScreens ?? RoomLimits.reserveFor(total),
    );
  }

  /// Stores [limits].
  Future<void> save(RoomLimits limits) async {
    await _preferences.setInt(_devicesKey, limits.devices);
    await _preferences.setInt(_reservedKey, limits.reservedScreens);
  }
}

/// What the host types: `null` while a field holds no valid number.
@visibleForTesting
RoomLimits? roomLimitsFromInput(String devices, String reservedScreens) {
  final total = RoomLimits.parseDevices(devices);
  final reserve = int.tryParse(reservedScreens.trim());
  if (total == null ||
      reserve == null ||
      reserve < 0 ||
      reserve > RoomLimits.maxReservedScreens ||
      reserve >= total) {
    return null;
  }
  return RoomLimits(devices: total, reservedScreens: reserve);
}

/// Whether this kind of device was measured as a host beyond the default
/// room size: only desktop apps (`docs/performance.md`, section 2).
bool get _measuredBeyondDefault =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.macOS);

/// The two numbers in the advanced settings.
class RoomLimitSettings extends StatefulWidget {
  /// Creates the fields.
  const RoomLimitSettings({super.key});

  @override
  State<RoomLimitSettings> createState() => _RoomLimitSettingsState();
}

class _RoomLimitSettingsState extends State<RoomLimitSettings> {
  final _devices = TextEditingController();
  final _reserved = TextEditingController();
  RoomLimits? _stored;
  String? _saveError;

  @override
  void initState() {
    super.initState();
    RoomLimitSettingsStore.instance.load().then((limits) {
      if (!mounted) return;
      setState(() {
        _stored = limits;
        _devices.text = '${limits.devices}';
        _reserved.text = '${limits.reservedScreens}';
      });
    });
  }

  @override
  void dispose() {
    _devices.dispose();
    _reserved.dispose();
    super.dispose();
  }

  Future<void> _changed() async {
    final limits = roomLimitsFromInput(_devices.text, _reserved.text);
    setState(() => _saveError = null);
    if (limits == null || limits == _stored) return;
    final previous = _stored;
    setState(() => _stored = limits);
    try {
      await RoomLimitSettingsStore.instance.save(limits);
    } on Object {
      if (!mounted) return;
      setState(() {
        _stored = previous;
        _saveError = 'The setting could not be saved. Try again.';
      });
    }
  }

  String? _devicesError(BuildContext context) =>
      RoomLimits.parseDevices(_devices.text) == null
      ? context.tr('Gib eine ganze Zahl von {0} bis {1} ein.', [
          RoomLimits.minDevices,
          RoomLimits.maxDevices,
        ])
      : null;

  String? _reservedError(BuildContext context) {
    final total = RoomLimits.parseDevices(_devices.text);
    final reserve = int.tryParse(_reserved.text.trim());
    final most = total == null || total - 1 > RoomLimits.maxReservedScreens
        ? RoomLimits.maxReservedScreens
        : total - 1;
    return reserve == null || reserve < 0 || reserve > most
        ? context.tr('Gib eine ganze Zahl von {0} bis {1} ein.', [0, most])
        : null;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final limits = roomLimitsFromInput(_devices.text, _reserved.text);
    final loaded = _stored != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.tr('Geräte pro Raum'),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: QuizmoSpace.xs),
        Text(
          context.tr(
            'Wie viele Geräte ein Raum aufnimmt, den dieses Gerät hostet: Spieler, TVs und Co-Hosts zusammen. Standard: {0}. Gilt ab dem nächsten Raum, den du öffnest.',
            [RoomLimits.defaultDevices],
          ),
        ),
        const SizedBox(height: QuizmoSpace.md),
        TextField(
          key: const ValueKey('settings-room-devices'),
          controller: _devices,
          enabled: loaded,
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(4),
          ],
          decoration: InputDecoration(
            labelText: context.tr('Geräte insgesamt'),
            errorText: loaded ? _devicesError(context) : null,
          ),
          onChanged: (_) => unawaited(_changed()),
        ),
        const SizedBox(height: QuizmoSpace.md),
        TextField(
          key: const ValueKey('settings-room-reserved'),
          controller: _reserved,
          enabled: loaded,
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(2),
          ],
          decoration: InputDecoration(
            labelText: context.tr('Davon frei gehalten für TVs und Co-Hosts'),
            helperText: limits == null
                ? null
                : context.tr('Bis zu {0} Spielergeräte.', [limits.players]),
            errorText: loaded ? _reservedError(context) : null,
          ),
          onChanged: (_) => unawaited(_changed()),
        ),
        if (limits != null &&
            limits.devices > RoomLimits.defaultDevices &&
            !_measuredBeyondDefault)
          Padding(
            padding: const EdgeInsets.only(top: QuizmoSpace.sm),
            child: _Notice(
              key: const ValueKey('settings-room-unmeasured'),
              icon: Icons.warning_amber_outlined,
              color: scheme.tertiary,
              text: context.tr(
                'Mehr als {0} Geräte sind bisher nur mit der Desktop-App als Host gemessen. Auf diesem Gerät und über einen Internet-Server ist es ungetestet; dort gilt außerdem höchstens die Grenze des Servers.',
                [RoomLimits.defaultDevices],
              ),
            ),
          ),
        if (_saveError != null)
          Padding(
            padding: const EdgeInsets.only(top: QuizmoSpace.sm),
            child: Semantics(
              liveRegion: true,
              child: _Notice(
                icon: Icons.error_outline,
                color: scheme.error,
                text: context.tr(_saveError!),
              ),
            ),
          ),
      ],
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({
    required this.icon,
    required this.color,
    required this.text,
    super.key,
  });

  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, size: 20, color: color),
      const SizedBox(width: QuizmoSpace.sm),
      Expanded(child: Text(text)),
    ],
  );
}
