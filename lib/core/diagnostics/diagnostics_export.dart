/// The logs as one ZIP file (#227): an overview, a common timeline and one
/// file per device.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'diagnostic_log.dart';
import 'diagnostics_collector.dart';

/// One log with the name it has in the export.
typedef _Named = ({
  String label,
  String file,
  String details,
  List<DiagnosticEntry> entries,
});

/// The export of a whole room. With [withNames] the overview names the
/// players, otherwise only their numbers appear.
Uint8List exportRoomDiagnostics(
  DiagnosticsCollector room, {
  required bool withNames,
  DateTime? now,
}) {
  final devices = room.devices;
  final host = room.hostLog;
  final labels = {for (final device in devices) device.id: device.label};
  final logs = <_Named>[
    if (room.earlierHostEntries.isNotEmpty)
      (
        label: 'HOST-0',
        file: 'host-before-restart',
        details: 'the host before it was restarted',
        entries: room.earlierHostEntries,
      ),
    (
      label: 'HOST',
      file: 'host',
      details: _details(host.app, host.platform, host.dropped),
      entries: host.entries,
    ),
    for (final device in devices)
      for (final (index, log) in device.logs.values.indexed)
        if (log.lastSeq > 0)
          (
            label: index == 0 ? device.label : '${device.label}.${index + 1}',
            file:
                '${device.label.toLowerCase()}'
                '${index == 0 ? '' : '-${index + 1}'}',
            details: _details(log.app, log.platform, log.dropped),
            entries: log.entries,
          ),
  ];
  final overview = StringBuffer()
    ..writeln('Quizmo technical log')
    ..writeln('Exported: ${_date(now ?? DateTime.now())}')
    ..writeln('Collecting logs: ${room.enabled ? 'on' : 'OFF'}')
    ..writeln('All times are the clock of the host (local time).')
    ..writeln()
    ..writeln('HOST: ${logs.firstWhere((l) => l.label == 'HOST').details}');
  for (final device in devices) {
    final who = switch (device.role) {
      DiagnosticRole.player => 'player',
      DiagnosticRole.tv => 'TV',
      DiagnosticRole.coHost => 'co-host',
    };
    final name = withNames && device.name != null ? ' "${device.name}"' : '';
    overview.writeln(
      '${device.label}: $who$name, '
      '${device.connected ? 'connected' : 'not connected any more'}, '
      '${_statusText(device.status, room)}',
    );
    for (final (index, log) in device.logs.values.indexed) {
      if (log.lastSeq == 0) continue;
      overview.writeln(
        '    ${index == 0 ? device.label : '${device.label}.${index + 1}'}: '
        '${log.entries.length} entries, '
        '${_details(log.app, log.platform, log.dropped)}',
      );
    }
  }
  if (room.isFull) {
    overview
      ..writeln()
      ..writeln('The room reached its size limit; later entries are missing.');
  }
  return _zip(overview.toString(), logs, labels);
}

/// The export of this device alone, with the log of its last hosted game.
Uint8List exportDeviceDiagnostics(
  DiagnosticLog log, {
  List<DiagnosticEntry> lastHostedGame = const [],
  DateTime? now,
}) {
  final logs = <_Named>[
    if (lastHostedGame.isNotEmpty)
      (
        label: 'LAST',
        file: 'last-hosted-game',
        details: 'the last game hosted on this device',
        entries: lastHostedGame,
      ),
    (
      label: 'DEVICE',
      file: 'device',
      details: _details(log.app, log.platform, log.dropped),
      entries: log.entries,
    ),
  ];
  final overview = StringBuffer()
    ..writeln('Quizmo technical log of one device')
    ..writeln('Exported: ${_date(now ?? DateTime.now())}')
    ..writeln('All times are the clock of this device (local time).')
    ..writeln();
  for (final log in logs) {
    overview.writeln(
      '${log.label}: ${log.entries.length} entries, ${log.details}',
    );
  }
  return _zip(overview.toString(), logs, const {});
}

String _details(String app, String platform, int dropped) => [
  app.isEmpty ? 'version unknown' : 'Quizmo $app',
  if (platform.isNotEmpty) platform,
  if (dropped > 0) '$dropped older entries dropped',
].join(', ');

String _statusText(DiagnosticDeviceStatus status, DiagnosticsCollector room) =>
    switch (status) {
      DiagnosticDeviceStatus.complete => 'log complete',
      DiagnosticDeviceStatus.partial => 'LOG INCOMPLETE',
      DiagnosticDeviceStatus.waiting => 'LOG MISSING: still being sent',
      DiagnosticDeviceStatus.notAsked =>
        room.enabled
            ? 'LOG MISSING: not collected yet'
            : 'LOG MISSING: collecting is switched off',
      DiagnosticDeviceStatus.noAnswer =>
        'LOG MISSING: the device did not answer',
      DiagnosticDeviceStatus.gone =>
        'LOG MISSING: the device left, or the game was closed, before its log '
            'was collected',
      DiagnosticDeviceStatus.tooOld =>
        'LOG MISSING: older version of Quizmo without a log',
      DiagnosticDeviceStatus.hostDevice => 'same device as the host, see HOST',
    };

Uint8List _zip(String overview, List<_Named> logs, Map<String, String> labels) {
  // Player ids become the numbers of the overview, everywhere.
  String readable(String text) => text.replaceAllMapped(
    RegExp(r'player-[a-z0-9]+'),
    (match) => labels[match[0]] ?? match[0]!,
  );
  String line(DiagnosticEntry entry, [String? label]) {
    final buffer = StringBuffer(
      _date(DateTime.fromMicrosecondsSinceEpoch(entry.atMicros)),
    );
    if (label != null) buffer.write('  ${label.padRight(7)}');
    buffer.write(
      '  ${entry.level.name.toUpperCase().padRight(7)}  '
      '${entry.kind.name.padRight(10)}  ${readable(entry.message)}',
    );
    for (final frame in (entry.stack ?? '').split('\n')) {
      if (frame.isNotEmpty) buffer.write('\n        $frame');
    }
    return buffer.toString();
  }

  final timeline = [
    for (final log in logs)
      for (final entry in log.entries) (label: log.label, entry: entry),
  ];
  // Entries of the same moment keep the order of their device.
  final order = List.generate(timeline.length, (index) => index)
    ..sort((a, b) {
      final time = timeline[a].entry.atMicros.compareTo(
        timeline[b].entry.atMicros,
      );
      return time != 0 ? time : a.compareTo(b);
    });
  final archive = Archive();
  void file(String name, String text) =>
      archive.addFile(ArchiveFile.bytes(name, utf8.encode('$text\n')));
  file('overview.txt', overview);
  file(
    'timeline.txt',
    [
      for (final index in order)
        line(timeline[index].entry, timeline[index].label),
    ].join('\n'),
  );
  for (final log in logs) {
    file(
      'devices/${log.file}.txt',
      [for (final entry in log.entries) line(entry)].join('\n'),
    );
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

String _date(DateTime at) {
  String pad(int value, [int width = 2]) => '$value'.padLeft(width, '0');
  return '${pad(at.year, 4)}-${pad(at.month)}-${pad(at.day)} '
      '${pad(at.hour)}:${pad(at.minute)}:${pad(at.second)}'
      '.${pad(at.millisecond, 3)}';
}
