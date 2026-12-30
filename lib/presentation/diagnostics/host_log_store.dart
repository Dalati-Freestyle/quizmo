/// Keeps the technical log of the last hosted game across a crash (#227),
/// next to the saved game. One game only, replaced by the next.
library;

import 'dart:async';
import 'dart:convert';

import '../../core/diagnostics/diagnostic_log.dart';
import '../../core/diagnostics/diagnostics_collector.dart';
import '../../core/models/json.dart';
import 'host_log_file_io.dart'
    if (dart.library.js_interop) 'host_log_file_web.dart';

/// Reads and writes the one document.
abstract interface class HostLogFile {
  Future<String?> read();
  Future<void> write(String contents);
}

/// The stored log.
class HostLogStore {
  /// Creates a store on [file].
  HostLogStore([HostLogFile? file]) : _file = file ?? createHostLogFile();

  /// The store of this device; tests replace it.
  static HostLogStore instance = HostLogStore();

  final HostLogFile _file;

  /// The entries of the last hosted game, empty when there are none.
  Future<List<DiagnosticEntry>> read() async {
    try {
      final text = await _file.read();
      if (text == null) return const [];
      return (jsonDecode(text) as JsonMap).readList(
        'entries',
        DiagnosticEntry.fromJson,
      );
    } on Object {
      return const [];
    }
  }

  /// Replaces them. A log that cannot be saved never disturbs the game.
  Future<void> write(List<DiagnosticEntry> entries) async {
    try {
      await _file.write(
        jsonEncode({
          'entries': [for (final entry in entries) entry.toJson()],
        }),
      );
    } on Object {
      // No space or no storage: the log stays in memory.
    }
  }
}

/// Saves the log of the host while its lobby is open.
class HostLogJournal {
  /// Starts to save the log of [collector]. A [continued] game keeps the
  /// entries from before the crash.
  HostLogJournal(this.collector, {required bool continued, HostLogStore? store})
    : _store = store ?? HostLogStore.instance,
      _firstSeq = collector.hostLog.entries.lastOrNull?.seq ?? 0 {
    _ready = continued
        ? _store.read().then(
            (entries) => collector.earlierHostEntries = entries,
          )
        : Future.value();
    collector.hostLog.onEntry = _noted;
  }

  final DiagnosticsCollector collector;
  final HostLogStore _store;
  final int _firstSeq;
  late final Future<void> _ready;
  Timer? _timer;
  bool _soon = false;

  /// How long entries may wait for the next save, and how long an error may.
  static const interval = Duration(seconds: 10);
  static const errorInterval = Duration(seconds: 1);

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
    final kept = DiagnosticBuffer();
    var seq = 0;
    for (final entry in [
      ...collector.earlierHostEntries,
      for (final entry in collector.hostLog.entries)
        if (entry.seq > _firstSeq) entry,
    ]) {
      kept.add(entry.withSeq(++seq));
    }
    await _store.write(kept.entries);
  }

  /// Saves a last time.
  Future<void> close() {
    _timer?.cancel();
    if (collector.hostLog.onEntry == _noted) collector.hostLog.onEntry = null;
    return _save();
  }
}
