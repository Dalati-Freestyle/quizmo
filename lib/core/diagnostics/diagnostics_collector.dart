/// The logs of a room at its host (#227): who was connected, what each device
/// sent, and the export. Lives as long as the lobby; the host keeps it next
/// to the saved game ([DiagnosticsCollector.encodeDevices]).
library;

import 'dart:async';
import 'dart:convert';

import '../models/json.dart';
import 'diagnostic_log.dart';

/// What a device is in the room.
enum DiagnosticRole { player, tv, coHost }

/// How far the log of a device is.
enum DiagnosticDeviceStatus {
  /// Everything up to the last request is here.
  complete,

  /// Asked, or about to be asked.
  waiting,

  /// Nothing asked yet.
  notAsked,

  /// Some of it is here, the rest did not come.
  partial,

  /// Connected, but it never answered.
  noAnswer,

  /// Gone before it was asked.
  gone,

  /// An older app without a log.
  tooOld,

  /// The device the host itself runs on; its log is the one of the host.
  hostDevice,
}

/// One log (one run of the app) of a device.
final class DeviceLog {
  DeviceLog._(this.id);

  /// Names the run of the app, see [DiagnosticLog.id].
  final String id;

  String app = '';
  String platform = '';

  /// The last entry that arrived; the next request asks for what follows.
  int lastSeq = 0;

  /// Entries the device itself had to drop.
  int droppedThere = 0;

  final DiagnosticBuffer _buffer = DiagnosticBuffer(maxNormal: 2000);

  /// What arrived, on the host clock.
  List<DiagnosticEntry> get entries => _buffer.entries;

  /// [entries] as one line of JSON, written once until more arrive.
  String get _line =>
      _encoded ??= jsonEncode([for (final entry in entries) entry.toJson()]);
  String? _encoded;

  /// Entries dropped on the device or here.
  int get dropped => droppedThere + _buffer.dropped;
}

/// A device that was in the room.
final class DiagnosticDevice {
  DiagnosticDevice._(this.id, this.number, this.role);

  /// Player id, or the connection of a TV or co-host.
  final String id;

  /// One-based within its role.
  final int number;

  final DiagnosticRole role;

  /// Name of the player, only for an export that may show it.
  String? name;

  bool connected = true;
  bool supported = true;
  bool isHostDevice = false;

  /// Whether a request is open.
  bool asked = false;

  /// Whether the last request was answered to its end.
  bool answered = false;

  /// Whether a request ran out of time.
  bool failed = false;

  /// The logs of this device; a reloaded page starts a new one.
  final Map<String, DeviceLog> logs = {};

  /// Short name in the export: `P1`, `TV1`, `C1`.
  String get label => switch (role) {
    DiagnosticRole.player => 'P$number',
    DiagnosticRole.tv => 'TV$number',
    DiagnosticRole.coHost => 'C$number',
  };

  bool get _hasEntries => logs.values.any((log) => log.lastSeq > 0);

  DiagnosticDeviceStatus get status {
    if (isHostDevice) return DiagnosticDeviceStatus.hostDevice;
    if (!supported) return DiagnosticDeviceStatus.tooOld;
    if (asked) return DiagnosticDeviceStatus.waiting;
    if (answered) return DiagnosticDeviceStatus.complete;
    if (_hasEntries) return DiagnosticDeviceStatus.partial;
    if (failed) return DiagnosticDeviceStatus.noAnswer;
    return connected
        ? DiagnosticDeviceStatus.notAsked
        : DiagnosticDeviceStatus.gone;
  }
}

/// Collects the logs of the devices of a room.
class DiagnosticsCollector {
  /// Creates a collector for the host whose own log is [hostLog].
  DiagnosticsCollector({
    DiagnosticLog? hostLog,
    bool enabled = true,
    this.maxTotalSize = 16 * 1024 * 1024,
  }) : hostLog = hostLog ?? DiagnosticLog.device,
       _enabled = enabled;

  /// The log of the host device.
  final DiagnosticLog hostLog;

  /// Most characters of all devices together.
  final int maxTotalSize;

  /// The log of the host before a crash, when its game was continued.
  List<DiagnosticEntry> earlierHostEntries = const [];

  final Map<String, DiagnosticDevice> _devices = {};
  final Map<String, DiagnosticDevice> _byLog = {};
  final _changes = StreamController<void>.broadcast();
  final _requests = StreamController<void>.broadcast(sync: true);
  bool _enabled;

  /// Fires when a device or its log changed.
  Stream<void> get changes => _changes.stream;

  /// Fires when the host asks every device for its log.
  Stream<void> get requests => _requests.stream;

  /// Whether logs may leave the devices.
  bool get enabled => _enabled;
  set enabled(bool value) {
    if (value == _enabled) return;
    _enabled = value;
    hostLog.add(
      DiagnosticKind.app,
      'Collecting logs switched ${value ? 'on' : 'off'}',
    );
    _changed();
  }

  /// Every device that was in the room, in the order of joining.
  List<DiagnosticDevice> get devices => List.unmodifiable(_devices.values);

  /// Whether the room reached [maxTotalSize]; nothing more is taken then.
  bool get isFull => _size > maxTotalSize;

  int get _size => _devices.values.fold(
    0,
    (sum, device) =>
        sum + device.logs.values.fold(0, (sum, log) => sum + log._buffer.size),
  );

  /// Every device and its logs for the next time this game is opened (#255):
  /// a line about the devices, then the entries of one log per line. Without
  /// the names of the players, the saved game knows them. Logs that do not
  /// fit into [maxSize] characters are left out.
  String encodeDevices({required String session, required int maxSize}) {
    final lines = <String>[];
    var size = 0;
    JsonMap describe(DiagnosticDevice device) {
      final logs = <JsonMap>[];
      var complete = true;
      for (final log in device.logs.values) {
        if (log.lastSeq == 0) continue;
        if (size + log._line.length > maxSize) {
          complete = false;
          continue;
        }
        size += log._line.length;
        lines.add(log._line);
        logs.add({
          'id': log.id,
          'app': log.app,
          'platform': log.platform,
          'lastSeq': log.lastSeq,
          'dropped': log.dropped,
        });
      }
      return {
        'id': device.id,
        'role': device.role.name,
        'supported': device.supported,
        'hostDevice': device.isHostDevice,
        'answered': device.answered && complete,
        'failed': device.failed,
        'logs': logs,
      };
    }

    final header = jsonEncode({
      'session': session,
      'devices': [for (final device in _devices.values) describe(device)],
    });
    return [header, ...lines].join('\n');
  }

  /// Takes back what [encodeDevices] wrote for the same [session]; another
  /// game is ignored. [names] are the players of the saved game: whoever is
  /// not in [contents] appears without a log.
  void restoreDevices(
    String? contents, {
    required String session,
    Map<String, String> names = const {},
  }) {
    final lines = contents?.split('\n') ?? const [];
    final header = lines.isEmpty ? null : jsonDecode(lines.first);
    if (header is JsonMap && header['session'] == session) {
      var line = 1;
      for (final json in header.readList('devices', (json) => json)) {
        final id = json.readString('id');
        final role = DiagnosticRole.values.byName(json.readString('role'));
        final device = _devices.putIfAbsent(id, () => _newDevice(id, role))
          ..supported = json.readBool('supported')
          ..isHostDevice = json.readBool('hostDevice')
          ..answered = json.readBool('answered')
          ..failed = json.readBool('failed');
        for (final log in json.readList('logs', (json) => json)) {
          final entries = jsonDecode(lines[line++]) as List;
          final logId = log.readString('id');
          if (_byLog.containsKey(logId)) continue;
          final restored = device.logs[logId] = DeviceLog._(logId)
            ..app = log.readString('app')
            ..platform = log.readString('platform')
            ..lastSeq = log.readInt('lastSeq')
            ..droppedThere = log.readInt('dropped');
          for (final entry in entries) {
            restored._buffer.add(DiagnosticEntry.fromJson(entry as JsonMap));
          }
          _byLog[logId] = device;
        }
      }
    }
    for (final MapEntry(key: id, value: name) in names.entries) {
      _devices
              .putIfAbsent(id, () => _newDevice(id, DiagnosticRole.player))
              .name ??=
          name;
    }
    _changed();
  }

  DiagnosticDevice _newDevice(String id, DiagnosticRole role) =>
      DiagnosticDevice._(
        id,
        1 + _devices.values.where((other) => other.role == role).length,
        role,
      )..connected = false;

  /// Asks every connected device for its log.
  void collect() {
    if (_enabled && !_requests.isClosed) _requests.add(null);
  }

  /// A device entered the room; [logId] is `null` for an older app. Returns
  /// it and whether it was here before.
  ({DiagnosticDevice device, bool returning}) connected(
    String id,
    DiagnosticRole role, {
    String? logId,
    String? name,
  }) {
    // A TV gets a new connection every time, but keeps its log.
    final known =
        _devices[id] ??
        switch (_byLog[logId]) {
          final device?
              when device.role == role && role != DiagnosticRole.player =>
            device,
          _ => null,
        };
    final device = known ?? _newDevice(id, role);
    if (known == null) _devices[id] = device;
    device
      ..name = name ?? device.name
      ..connected = true
      ..supported = logId != null || device.logs.isNotEmpty
      ..isHostDevice = logId == hostLog.id;
    if (logId != null && !device.logs.containsKey(logId)) {
      // A page that reloads over and over keeps its last logs only.
      if (device.logs.length >= 5) {
        final oldest = device.logs.keys.first;
        device.logs.remove(oldest);
        _byLog.remove(oldest);
      }
      device.logs[logId] = DeviceLog._(logId);
      _byLog[logId] = device;
      device.answered = false;
    }
    _changed();
    return (device: device, returning: known != null);
  }

  /// [device] left the room.
  void disconnected(DiagnosticDevice device) {
    device
      ..connected = false
      ..asked = false;
    _changed();
  }

  /// [device] is asked for its log.
  void asking(DiagnosticDevice device) {
    device
      ..asked = true
      ..failed = false;
    _changed();
  }

  /// [device] did not answer in time.
  void gaveUp(DiagnosticDevice device) {
    device
      ..asked = false
      ..answered = false
      ..failed = true;
    _changed();
  }

  /// Takes a piece of the log [logId]; whether the next one is wanted.
  bool receive(
    DiagnosticDevice device,
    String logId, {
    required List<DiagnosticEntry> entries,
    required bool more,
    required String app,
    required String platform,
    int dropped = 0,
  }) {
    final log = device.logs[logId];
    if (log == null || !_enabled) return false;
    final before = log.lastSeq;
    if (!isFull) {
      log
        ..app = _short(app)
        ..platform = _short(platform)
        ..droppedThere = dropped.clamp(0, 1 << 30);
      for (final entry in entries) {
        if (entry.seq <= log.lastSeq) continue;
        log.lastSeq = entry.seq;
        log._buffer.add(entry);
        log._encoded = null;
      }
    }
    // A device that announces more without sending any goes on for ever.
    final goesOn = more && !isFull && log.lastSeq > before;
    if (!goesOn) {
      device
        ..asked = false
        ..answered = !more && !isFull;
    }
    _changed();
    return goesOn;
  }

  static String _short(String text) =>
      text.length <= 200 ? text : text.substring(0, 200);

  void _changed() {
    if (!_changes.isClosed) _changes.add(null);
  }

  Future<void> dispose() async {
    await _changes.close();
    await _requests.close();
  }
}
