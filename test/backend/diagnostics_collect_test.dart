/// The technical logs of all devices at the host (#227), over real sockets.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/backend/embedded_server.dart';
import 'package:quizmo/core/data/sample_quiz.dart';
import 'package:quizmo/core/diagnostics/diagnostic_log.dart';
import 'package:quizmo/core/diagnostics/diagnostics_collector.dart';
import 'package:quizmo/core/diagnostics/diagnostics_export.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/net/quiz_client.dart';
import 'package:quizmo/core/protocol/messages.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// A cable that can be cut: forwards to the host until [cut].
final class _Cable {
  _Cable._(this._listener);
  final ServerSocket _listener;
  final List<Socket> _ends = [];

  static Future<_Cable> to(int port) async {
    final cable = _Cable._(
      await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
    );
    cable._listener.listen((near) async {
      final far = await Socket.connect(InternetAddress.loopbackIPv4, port);
      cable._ends.addAll([near, far]);
      void join(Socket from, Socket into) => from.listen(
        (data) {
          try {
            into.add(data);
          } on Object {
            // Cut meanwhile.
          }
        },
        onError: (Object _) => into.destroy(),
        onDone: into.destroy,
      );
      unawaited(near.done.then<void>((_) {}, onError: (Object _) {}));
      unawaited(far.done.then<void>((_) {}, onError: (Object _) {}));
      join(near, far);
      join(far, near);
    });
    return cable;
  }

  Uri get uri => Uri.parse('http://127.0.0.1:${_listener.port}');

  void cut() {
    for (final end in _ends) {
      end.destroy();
    }
    _ends.clear();
  }

  Future<void> close() async {
    cut();
    await _listener.close();
  }
}

void main() {
  late QuizEngineBloc engine;
  late DiagnosticsCollector room;
  late EmbeddedServer server;
  late Uri host;
  final clients = <QuizClient>[];

  QuizClient device(DiagnosticLog log, [Uri? uri]) {
    final client = QuizClient(baseUri: uri ?? host, log: log);
    clients.add(client);
    return client;
  }

  Future<void> until(bool Function() done, [String? what]) async {
    final watch = Stopwatch()..start();
    while (!done()) {
      if (watch.elapsed > const Duration(seconds: 15)) {
        fail('Timeout: ${what ?? 'condition'}');
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  Map<String, String> export({bool withNames = false}) => {
    for (final file
        in ZipDecoder()
            .decodeBytes(exportRoomDiagnostics(room, withNames: withNames))
            .files)
      file.name: utf8.decode(file.content),
  };

  DiagnosticDeviceStatus statusOf(String label) =>
      room.devices.firstWhere((device) => device.label == label).status;

  setUp(() async {
    engine = QuizEngineBloc(questionBank: sampleQuestionBank);
    room = DiagnosticsCollector(hostLog: DiagnosticLog());
    server = EmbeddedServer(engine: engine, diagnostics: room);
    // As the host app does it (`HostServerCubit`).
    server.logs.listen(
      (entry) => room.hostLog.add(DiagnosticKind.server, entry.message),
    );
    host = (await server.start(port: 0)).loopbackUri;
  });

  tearDown(() async {
    for (final client in clients) {
      await client.dispose();
    }
    clients.clear();
    await server.dispose();
    await engine.close();
    await room.dispose();
  });

  test('after a game the export has all devices in one timeline', () async {
    final logs = [for (var i = 0; i < 3; i++) DiagnosticLog()];
    final ada = device(logs[0]..app = '1.11.0+223');
    final ben = device(logs[1]);
    final tv = device(logs[2]);
    final notices = <bool>[];
    ada.logCollected.listen(notices.add);
    await ada.connect(name: 'Ada Lovelace');
    await ben.connect(name: 'Ben');
    await tv.watch();
    // An error nobody caught on a phone.
    try {
      throw StateError('broken view');
    } on StateError catch (error, stack) {
      logs[0].addError(error, stack);
    }
    engine
      ..add(const SetChatSettingsEvent(enabled: true))
      ..add(const StartRoundEvent('q-capital'));
    await until(() => engine.state.game.round.question != null);
    await until(() => logs[1].entries.last.message.startsWith('Round'));
    ada
      ..postChat('Geheimer Chattext')
      ..submitChoice(questionId: 'q-capital', optionId: 'b');
    await until(() => engine.state.game.round.answers.isNotEmpty);
    engine.add(const FinishQuizEvent(early: true));
    await until(() => engine.state.game.isFinished);
    await until(
      () => room.devices.every(
        (device) => device.status == DiagnosticDeviceStatus.complete,
      ),
      'all logs',
    );
    expect(notices, contains(true));

    final files = export();
    expect(
      files.keys,
      containsAll([
        'overview.txt',
        'timeline.txt',
        'devices/host.txt',
        'devices/p1.txt',
        'devices/p2.txt',
        'devices/tv1.txt',
      ]),
    );
    final timeline = files['timeline.txt']!;
    for (final label in ['HOST', 'P1', 'P2', 'TV1']) {
      expect(timeline, contains('  $label '), reason: label);
    }
    expect(timeline, contains('Uncaught: StateError: Bad state: broken view'));
    expect(timeline, contains('diagnostics_collect_test.dart'));
    expect(timeline, contains('Round acceptingAnswers (multiple choice)'));
    // The ids of the roster became the numbers of the overview.
    expect(timeline, isNot(contains(ada.playerId!)));
    // One clock: every line is in order.
    final times = [
      for (final line in timeline.split('\n'))
        if (line.startsWith('20')) line.substring(0, 23),
    ];
    expect(times, [...times]..sort());

    final everything = files.values.join('\n');
    for (final secret in [
      ada.resumeToken!,
      ben.resumeToken!,
      ada.mediaBaseUri.queryParameters['access']!,
      'Geheimer Chattext',
      'Canberra',
      'Hauptstadt',
      'Ada Lovelace',
      '127.0.0.1',
    ]) {
      expect(everything, isNot(contains(secret)), reason: secret);
    }
    expect(files['overview.txt'], contains('P1: player, connected, log comp'));
    expect(files['overview.txt'], contains('Quizmo 1.11.0+223'));
    expect(
      export(withNames: true)['overview.txt'],
      contains('P1: player "Ada Lovelace"'),
    );
  });

  test('a lost connection is seen from both sides', () async {
    final cable = await _Cable.to(host.port);
    addTearDown(cable.close);
    final log = DiagnosticLog();
    final first = device(log, cable.uri);
    await first.connect(name: 'Ada');
    final id = first.playerId!;
    final token = first.resumeToken!;
    cable.cut();
    await until(() => first.status == QuizClientStatus.disconnected);
    await until(() => engine.state.game.connectedPlayers.isEmpty);
    expect(statusOf('P1'), DiagnosticDeviceStatus.gone);

    // Back again: the log comes by itself, without the end of the game.
    final second = device(log, cable.uri);
    await second.connect(name: 'Ada', resumePlayerId: id, resumeToken: token);
    await until(() => statusOf('P1') == DiagnosticDeviceStatus.complete);
    expect(room.devices, hasLength(1));
    final files = export();
    expect(
      files['devices/p1.txt'],
      contains('disconnected (the connection closed, code'),
    );
    expect(
      files['devices/host.txt'],
      matches(RegExp(r'Participant P1 joined on socket conn-\d+')),
    );
    expect(
      files['devices/host.txt'],
      matches(RegExp(r'Socket conn-\d+ disconnected \(')),
    );
  });

  test('leaving on purpose is no lost connection (#257)', () async {
    final cable = await _Cable.to(host.port);
    addTearDown(cable.close);
    List<DiagnosticEntry> warnings(DiagnosticLog log) => [
      for (final entry in log.entries)
        if (entry.level != DiagnosticLevel.info) entry,
    ];
    final tvLog = DiagnosticLog(), playerLog = DiagnosticLog();
    final tv = device(tvLog);
    final player = device(playerLog, cable.uri);
    await tv.watch();
    await player.connect(name: 'Ada');
    final states = <QuizClientStatus>[];
    player.statuses.listen(states.add);
    await tv.dispose();
    await player.disconnect();
    expect(warnings(tvLog), isEmpty);
    expect(warnings(playerLog), isEmpty);
    expect(tvLog.entries.last.message, 'disconnected (left on purpose)');
    await pumpEventQueue();
    expect(states, [QuizClientStatus.disconnected]);

    // Joining again while the old socket still closes keeps the new one.
    await player.connect(name: 'Ada');
    unawaited(player.disconnect());
    await player.connect(name: 'Ada');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(player.status, QuizClientStatus.connected);
    expect(warnings(playerLog), isEmpty);

    cable.cut();
    await until(() => player.status == QuizClientStatus.disconnected);
    expect(
      warnings(playerLog).single.message,
      startsWith('disconnected (the connection closed, code'),
    );
  });

  test('switched off, no log leaves a device', () async {
    room.enabled = false;
    final log = DiagnosticLog();
    final ada = device(log);
    final told = <bool>[];
    ada.logCollected.listen(told.add);
    await ada.connect(name: 'Ada');
    room.collect();
    engine.add(const FinishQuizEvent(early: true));
    await until(() => told.isNotEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 700));
    expect(told, [false]);
    expect(room.devices.single.logs.values.single.lastSeq, 0);
    expect(export()['overview.txt'], contains('collecting is switched off'));

    // Switched on again, the device hears it and may be asked.
    room
      ..enabled = true
      ..collect();
    await until(() => statusOf('P1') == DiagnosticDeviceStatus.complete);
    expect(told.last, isTrue);
  });

  test('nothing travels while answers are open', () async {
    final ada = device(DiagnosticLog());
    await ada.connect(name: 'Ada');
    engine.add(const StartRoundEvent('q-capital'));
    await until(() => engine.state.game.round.status.acceptsInput);
    room.collect();
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    expect(statusOf('P1'), DiagnosticDeviceStatus.waiting);
    expect(room.devices.single.logs.values.single.lastSeq, 0);
    engine.add(const EndRoundEvent());
    await until(() => statusOf('P1') == DiagnosticDeviceStatus.complete);
  });

  test('an older app plays along and the overview says so', () async {
    final socket = WebSocketChannel.connect(
      host.replace(scheme: 'ws', path: '/ws'),
    );
    addTearDown(() => socket.sink.close());
    await socket.ready;
    final types = <Object?>[];
    socket.stream.listen(
      (frame) => types.add((jsonDecode(frame as String) as Map)['type']),
    );
    socket.sink.add(const JoinRequest(name: 'Alt').encode());
    await until(() => types.contains('joinAccepted'));
    room.collect();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(types, isNot(contains(DiagnosticsMessage.type)));
    expect(statusOf('P1'), DiagnosticDeviceStatus.tooOld);
    expect(export()['overview.txt'], contains('older version of Quizmo'));
  });

  test('a device cannot flood the host', () async {
    final socket = WebSocketChannel.connect(
      host.replace(scheme: 'ws', path: '/ws'),
    );
    addTearDown(() => socket.sink.close());
    await socket.ready;
    var asked = 0;
    var joined = false;
    var seq = 0;
    String piece() => DiagnosticsChunkMessage(
      logId: 'log-flood',
      more: true,
      entries: [
        for (var i = 0; i < 40; i++)
          DiagnosticEntry(
            seq: ++seq,
            atMicros: 0,
            level: DiagnosticLevel.error,
            kind: DiagnosticKind.app,
            message: 'word ' * 60,
          ),
      ],
    ).encode();
    socket.stream.listen((frame) {
      final json = jsonDecode(frame as String) as Map;
      joined |= json['type'] == 'joinAccepted';
      if (json['type'] == DiagnosticsMessage.type && json['after'] != null) {
        asked++;
        socket.sink.add(piece());
      }
    });
    socket.sink.add(
      const JoinRequest(name: 'Flut', diagnosticLog: 'log-flood').encode(),
    );
    await until(() => joined);
    // Nobody asked for this one.
    socket.sink.add(piece());
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final log = room.devices.single.logs.values.single;
    expect(log.entries, isEmpty);
    // It always has more: the host stops asking.
    room.collect();
    await until(() => statusOf('P1') == DiagnosticDeviceStatus.partial);
    expect(asked, lessThanOrEqualTo(60));
    expect(log.entries.length, lessThanOrEqualTo(200));
  });
}
