/// Keeps the technical logs of the last hosted game (#227), next to the saved
/// game: the log of the host across a crash, and what the devices sent until
/// the game is opened again (#255). One game only, replaced by the next.
library;

import 'dart:async';
import 'dart:convert';

import '../../core/diagnostics/diagnostic_log.dart';
import '../../core/diagnostics/diagnostics_collector.dart';
import '../../core/models/json.dart';
import 'host_log_file_io.dart'
    if (dart.library.js_interop) 'host_log_file_web.dart';

/// Reads and writes one document.
abstract interface class HostLogFile {
  Future<String?> read();
  Future<void> write(String contents);
  Future<void> delete();
}

/// The log of the host of one game.
final class StoredHostLog {
  const StoredHostLog({
    this.session,
    this.run,
    this.from = 0,
    this.earlier = const [],
    this.entries = const [],
  });

  factory StoredHostLog.fromJson(JsonMap json) => StoredHostLog(
    session: json.readStringOrNull('session'),
    run: json.readStringOrNull('run'),
    from: json.readIntOrNull('from') ?? 0,
    earlier: json['earlier'] == null
        ? const []
        : json.readList('earlier', DiagnosticEntry.fromJson),
    entries: json.readList('entries', DiagnosticEntry.fromJson),
  );

  /// The saved game it belongs to; `null` in files of older versions.
  final String? session;

  /// The run of the app that wrote [entries], see [DiagnosticLog.id].
  final String? run;

  /// The last entry of [run] before the game.
  final int from;

  /// What earlier runs of the app wrote about the same game.
  final List<DiagnosticEntry> earlier;

  /// What [run] wrote, with the numbers it has there.
  final List<DiagnosticEntry> entries;

  /// Everything from before the app was started as [log]. What the running
  /// app wrote is still in [log] itself (#256).
  List<DiagnosticEntry> before(DiagnosticLog log) {
    if (run == log.id) return earlier;
    final kept = DiagnosticBuffer();
    var seq = 0;
    for (final entry in [...earlier, ...entries]) {
      kept.add(entry.withSeq(++seq));
    }
    return kept.entries;
  }

  JsonMap toJson() => {
    'session': session,
    'run': run,
    'from': from,
    'earlier': [for (final entry in earlier) entry.toJson()],
    'entries': [for (final entry in entries) entry.toJson()],
  };
}

/// The stored logs.
class HostLogStore {
  /// Creates a store on [file] and, for the logs of the devices, [devices].
  HostLogStore([HostLogFile? file, HostLogFile? devices])
    : _file = file ?? createHostLogFile('diagnostics'),
      _devices = devices ?? createHostLogFile('diagnostics-devices');

  /// The store of this device; tests replace it.
  static HostLogStore instance = HostLogStore();

  final HostLogFile _file;
  final HostLogFile _devices;
  Future<void> _tail = Future.value();

  /// One after the other: a game opened again at once reads what closing it
  /// has just saved. A log that cannot be saved never disturbs the game.
  Future<T?> _inTurn<T>(Future<T?> Function() work) {
    final result = _tail.then<T?>((_) async {
      try {
        return await work();
      } on Object {
        // No space, no storage or a damaged file: the log stays in memory.
        return null;
      }
    });
    _tail = result;
    return result;
  }

  /// The log of the last hosted game, empty when there is none.
  Future<StoredHostLog> read() async =>
      await _inTurn(() async {
        final text = await _file.read();
        return text == null
            ? null
            : StoredHostLog.fromJson(jsonDecode(text) as JsonMap);
      }) ??
      const StoredHostLog();

  /// Replaces it.
  Future<void> write(StoredHostLog log) =>
      _inTurn(() => _file.write(jsonEncode(log.toJson())));

  /// What the devices sent, see [DiagnosticsCollector.encodeDevices].
  Future<String?> readDevices() => _inTurn(_devices.read);

  /// Replaces it.
  Future<void> writeDevices(String contents) =>
      _inTurn(() => _devices.write(contents));

  /// The saved game is gone, and nobody can open the logs of its devices any
  /// more.
  Future<void> deleteDevices() => _inTurn(_devices.delete);
}

/// Saves the logs of a lobby while it is open.
class HostLogJournal {
  /// Starts to save the logs of [collector] for the saved game [session]. A
  /// [continued] game gets back what was saved for it; [playerNames] are its
  /// players.
  HostLogJournal(
    this.collector, {
    required this.session,
    required bool continued,
    Map<String, String> playerNames = const {},
    HostLogStore? store,
  }) : _store = store ?? HostLogStore.instance,
       _from = collector.hostLog.entries.lastOrNull?.seq ?? 0 {
    _ready = continued ? _restore(playerNames) : Future.value();
    collector.hostLog.onEntry = _noted;
    _changes = collector.changes.listen((_) {
      _devicesChanged = true;
      _devicesTimer ??= Timer(interval, () {
        _devicesTimer = null;
        unawaited(_saveDevices());
      });
    });
  }

  final DiagnosticsCollector collector;
  final String session;
  final HostLogStore _store;

  /// The last entry of the host before the game.
  int _from;
  late final Future<void> _ready;
  late final StreamSubscription<void> _changes;
  Timer? _timer;
  Timer? _devicesTimer;
  bool _soon = false;
  bool _devicesChanged = true;

  /// How long entries may wait for the next save, and how long an error may.
  static const interval = Duration(seconds: 10);
  static const errorInterval = Duration(seconds: 1);

  Future<void> _restore(Map<String, String> playerNames) async {
    final stored = await _store.read();
    // Files of older versions do not name their game.
    if (stored.session == null || stored.session == session) {
      collector.earlierHostEntries = stored.before(collector.hostLog);
      if (stored.run == collector.hostLog.id) _from = stored.from;
    }
    final devices = await _store.readDevices();
    try {
      collector.restoreDevices(devices, session: session, names: playerNames);
    } on Object {
      // A damaged file: the overview still names the players.
      collector.restoreDevices(null, session: session, names: playerNames);
    }
  }

  void _noted(DiagnosticEntry entry) {
    final urgent = entry.level == DiagnosticLevel.error;
    if (_timer != null && (_soon || !urgent)) return;
    _timer?.cancel();
    _soon = urgent;
    _timer = Timer(urgent ? errorInterval : interval, () {
      _timer = null;
      unawaited(_save());
    });
  }

  Future<void> _save() async {
    await _ready;
    await _store.write(
      StoredHostLog(
        session: session,
        run: collector.hostLog.id,
        from: _from,
        earlier: collector.earlierHostEntries,
        entries: [
          for (final entry in collector.hostLog.entries)
            if (entry.seq > _from) entry,
        ],
      ),
    );
  }

  Future<void> _saveDevices() async {
    await _ready;
    if (!_devicesChanged) return;
    _devicesChanged = false;
    await _store.writeDevices(
      collector.encodeDevices(session: session, maxSize: maxStoredDeviceLogs),
    );
  }

  /// Saves a last time.
  Future<void> close() async {
    _timer?.cancel();
    _devicesTimer?.cancel();
    unawaited(_changes.cancel());
    if (collector.hostLog.onEntry == _noted) collector.hostLog.onEntry = null;
    await Future.wait([_save(), _saveDevices()]);
  }
}
