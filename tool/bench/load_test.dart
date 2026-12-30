/// Load test of the embedded host (#121, #152): a real `EmbeddedServer` with
/// a real engine, the players in separate processes (`load_clients.dart`, 25
/// each), so the memory measured is the host's and the generator keeps up.
///
/// ```text
/// dart run tool/bench/load_test.dart [options] [players ...]
///     players          default 10 25 50 100 150 200 300 500
///     --stampede       every player joins at the same instant (otherwise 10
///                      per second, like a room filling up)
///     --attempts=N     how often a device tries to join (1 = no retry;
///                      default: the client's own)
///     --no-recovery    without saving the game (the app always saves; this
///                      is the setup of the #121 measurements)
///     --no-join-line   joins are handled as they arrive, as before #152 (for
///                      the before/after comparison)
///     --save-delay-ms=N  adds N ms to every save: a simulated slow storage
///                      (to see what a slow host does to a stampede; not a
///                      measurement of any real device)
///     --questions=N    multiple-choice questions per step (default 5); the
///                      score history guests receive grew with every one
///                      before 1.9.0
///     --per-process=N  simulated players per process (default 25); fewer
///                      spread the generator over more cores
///     --repeat=N       run every step N times (default 1)
///     --relay          through an internet relay (in the host's process,
///                      so the host's numbers include its work)
///     --sealed         the same with an encrypted room (#228)
///     --no-logs        without the technical logs of the devices (#227)
///     --out=NAME       writes docs/benchmarks/NAME.json (default load)
/// ```
/// `QUIZMO_LOAD_LOG=1` prints the host's log.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:quizmo/backend/embedded_server.dart';
import 'package:quizmo/backend/internet_server.dart';
import 'package:quizmo/backend/relay_host.dart';
import 'package:quizmo/backend/server_contract.dart';
import 'package:quizmo/backend/web_client_bundle.dart';
import 'package:quizmo/core/crypto/streaming_aead.dart' show randomBytes;
import 'package:quizmo/core/data/game_protocol_builder.dart';
import 'package:quizmo/core/data/session_checkpoint.dart';
import 'package:quizmo/core/data/session_recovery.dart';
import 'package:quizmo/core/data/session_recovery_store_io.dart';
import 'package:quizmo/core/diagnostics/diagnostic_log.dart';
import 'package:quizmo/core/diagnostics/diagnostics_collector.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/models/room_limits.dart';
import 'package:quizmo/core/protocol/messages.dart';
import 'package:web_socket_channel/io.dart';

/// Multiple-choice questions per step (`--questions`).
var _questions = 5;

/// Simulated players per process (`--per-process`).
var _perProcess = 25;

/// The test looks beyond the largest room the app accepts
/// (`RoomLimits.maxDevices`) to find out where that limit belongs.
const _largestStep = 1000;

/// Old generation limit of every player process in MB.
const _clientHeapMb = 1024;

/// A host beyond this resident size ends the run (the step failed): an
/// overloaded host queues snapshots without limit, and the test must not
/// take the machine down with it.
const _hostRssLimitMb = 6144;

/// The player processes start from one compiled kernel file: twenty
/// `dart run` at once would spend the first minute compiling.
Future<List<String>> _clientCommand() async {
  final directory = await Directory.systemTemp.createTemp('quizmo-load');
  final kernel = '${directory.path}${Platform.pathSeparator}load_clients.dill';
  final compiled = await Process.run(Platform.resolvedExecutable, [
    'compile',
    'kernel',
    'tool/bench/load_clients.dart',
    '-o',
    kernel,
  ]);
  if (compiled.exitCode == 0 && File(kernel).existsSync()) return [kernel];
  stderr.writeln('Kernel compilation failed, using dart run.');
  return ['run', 'tool/bench/load_clients.dart'];
}

/// Measures every save of the real store.
final class _TimedStore implements SessionRecoveryStore {
  _TimedStore(this._store, this._delay, this._onWrite);
  final SessionRecoveryStore _store;

  /// Added to every save: a *simulated* slow storage, not a measured device.
  final Duration _delay;
  final void Function(int micros) _onWrite;

  @override
  Future<void> acquire() => _store.acquire();
  @override
  Future<void> delete() => _store.delete();
  @override
  Future<RecoveryRecord?> read() => _store.read();
  @override
  Future<void> release() => _store.release();
  @override
  Future<void> write(String contents, String quizDocument) async {
    final watch = Stopwatch()..start();
    try {
      if (_delay > Duration.zero) await Future<void>.delayed(_delay);
      await _store.write(contents, quizDocument);
    } finally {
      _onWrite(watch.elapsedMicroseconds);
    }
  }
}

int _percentile(List<int> values, double p) {
  if (values.isEmpty) return -1;
  final sorted = [...values]..sort();
  return sorted[((sorted.length - 1) * p).round()];
}

Future<Map<String, Object?>> stage(
  int players, {
  required List<String> clientCommand,
  required bool stampede,
  required bool recovery,
  bool joinLine = true,
  bool relay = false,
  bool sealed = false,
  bool collectLogs = true,
  Duration saveDelay = Duration.zero,
  int? attempts,
}) async {
  final bank = <Question>[
    for (var i = 0; i < _questions; i++)
      MultipleChoiceQuestion(
        id: 'q$i',
        prompt: 'Frage $i',
        options: const [
          AnswerOption(id: 'a', label: 'A'),
          AnswerOption(id: 'b', label: 'B'),
          AnswerOption(id: 'c', label: 'C'),
          AnswerOption(id: 'd', label: 'D'),
        ],
        correctOptionId: 'a',
        timeLimit: const Duration(seconds: 6),
      ),
    const BuzzerQuestion(id: 'buzz', prompt: 'Buzzer', hostEndsRound: true),
  ];
  final engine = QuizEngineBloc(
    questionBank: bank,
    autoContinueBuzzer: false,
    buzzerLead: QuizEngineBloc.defaultBuzzerLead,
    recoverySessionId: recovery ? 'load-test-session-0123456789' : null,
  );
  // Like the app: every join and every broadcast waits until the game is
  // saved (`SessionRecovery`, the same file store as the desktop host).
  Directory? recoveryDirectory;
  SessionRecovery? saving;
  var saves = 0;
  var saveMicros = 0;
  var slowestSaveMicros = 0;
  if (recovery) {
    recoveryDirectory = await Directory.systemTemp.createTemp('quizmo-save');
    final now = DateTime.now().toUtc();
    saving = SessionRecovery(
      engine: engine,
      quiz: Quiz(
        id: 'load-test',
        name: 'Lasttest',
        description: '',
        category: '',
        createdAt: now,
        updatedAt: now,
        questions: bank,
      ),
      store: _TimedStore(
        FileSessionRecoveryStore(recoveryDirectory),
        saveDelay,
        (micros) {
          saves++;
          saveMicros += micros;
          if (micros > slowestSaveMicros) slowestSaveMicros = micros;
        },
      ),
    );
    await saving.start();
  }
  // The step decides the size of the room; the test has no TVs.
  final limits = RoomLimits(
    devices: players < RoomLimits.defaultDevices
        ? RoomLimits.defaultDevices
        : players,
    reservedScreens: 0,
  );
  const origin = 'https://quiz.example.com';
  final relayServer = relay
      ? InternetServer(
          publicOrigin: Uri.parse(origin),
          webClient: InMemoryWebClientBundle({'index.html': Uint8List(1)}),
          maxGuests: limits.devices,
        )
      : null;
  final roomKey = sealed ? randomBytes(32) : null;
  final diagnostics = collectLogs
      ? DiagnosticsCollector(hostLog: DiagnosticLog())
      : null;
  final EmbeddedQuizServer server = relayServer == null
      ? EmbeddedServer(
          engine: engine,
          serverName: 'Lasttest',
          joinLine: joinLine,
          limits: limits,
          diagnostics: diagnostics,
        )
      : RelayHost(
          engine: engine,
          origin: Uri.parse(
            'http://127.0.0.1:${await relayServer.start(port: 0)}',
          ),
          roomKey: roomKey,
          limits: limits,
          diagnostics: diagnostics,
          connect: (uri) =>
              IOWebSocketChannel.connect(uri, headers: {'Origin': origin}),
        );
  // Host side view of the join phase, from the server log.
  int? firstSocketAt;
  int? lastJoinAt;
  var roomFull = 0;
  final logs = server.logs.listen((entry) {
    if (entry.message.endsWith(' connected.')) {
      firstSocketAt ??= entry.atMicros;
    } else if (entry.message.endsWith(' joined.')) {
      lastJoinAt = entry.atMicros;
    } else if (entry.message.startsWith('Room full')) {
      roomFull++;
    }
    if (Platform.environment['QUIZMO_LOAD_LOG'] == '1' ||
        entry.level != ServerLogLevel.info) {
      stderr.writeln('host: ${entry.message}');
    }
  });
  final endpoint = await server.start(port: 0);
  final uri =
      endpoint.publicUri ?? Uri.parse('http://127.0.0.1:${endpoint.port}');
  var maxRss = ProcessInfo.currentRss;
  final processes = <Process>[];
  final sampler = Timer.periodic(const Duration(milliseconds: 100), (_) {
    if (ProcessInfo.currentRss > maxRss) maxRss = ProcessInfo.currentRss;
    if (maxRss > _hostRssLimitMb * 1024 * 1024) {
      stdout.writeln(
        jsonEncode({
          'players': players,
          'failed': 'host memory above $_hostRssLimitMb MB, run stopped',
          'hostMaxRssMb': maxRss ~/ (1024 * 1024),
        }),
      );
      for (final process in processes) {
        process.kill();
      }
      exit(3);
    }
  });
  // How long the host's event loop was busy in one piece: a timer due every
  // 5 ms that fires late shows what every socket had to wait for.
  final lags = <int>[];
  var lagWatch = Stopwatch()..start();
  final lagTimer = Timer.periodic(const Duration(milliseconds: 5), (_) {
    lags.add(lagWatch.elapsedMicroseconds - 5000);
    lagWatch = Stopwatch()..start();
  });
  final events = StreamController<Map<String, Object?>>.broadcast();
  for (var first = 0; first < players; first += _perProcess) {
    final process = await Process.start(
      Platform.resolvedExecutable,
      [
        // A generator that falls behind must fail, not eat the machine.
        '--old_gen_heap_size=$_clientHeapMb',
        ...clientCommand,
        '$uri',
        '${players - first < _perProcess ? players - first : _perProcess}',
        '$first',
        Platform.environment['QUIZMO_JOIN_GAP_MS'] ?? '100',
        stampede ? '1' : '0',
        ?attempts?.toString(),
      ],
      environment: {
        if (roomKey != null) 'QUIZMO_LOAD_KEY': base64Encode(roomKey),
      },
    );
    processes.add(process);
    unawaited(
      process.exitCode.then((code) {
        if (code == 0) return;
        // A generator died (out of memory, lost host): the step failed.
        stdout.writeln(
          jsonEncode({
            'players': players,
            'failed': 'a player process ended with exit code $code',
            'hostMaxRssMb': maxRss ~/ (1024 * 1024),
          }),
        );
        for (final other in processes) {
          other.kill();
        }
        exit(4);
      }),
    );
    process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .where((l) => l.startsWith('{'))
        .map((l) => jsonDecode(l) as Map<String, Object?>)
        .listen(events.add);
    process.stderr.transform(utf8.decoder).listen(stderr.write);
  }
  final joined = events.stream
      .where((m) => m['event'] == 'joined')
      .take(processes.length)
      .toList();
  final results = events.stream
      .where((m) => m['event'] == 'result')
      .take(processes.length)
      .toList();
  if (stampede) {
    await events.stream
        .where((m) => m['event'] == 'ready')
        .take(processes.length)
        .drain<void>()
        .timeout(const Duration(minutes: 5));
    // One instant for every process, far enough ahead to reach them all.
    final go = DateTime.now().microsecondsSinceEpoch + 1000000;
    for (final process in processes) {
      process.stdin.writeln('go $go');
      await process.stdin.flush();
    }
    final wait = go - DateTime.now().microsecondsSinceEpoch;
    if (wait > 0) await Future<void>.delayed(Duration(microseconds: wait));
  }
  lags.clear();
  final joinWatch = Stopwatch()..start();
  final joinReports = await joined.timeout(const Duration(minutes: 5));
  final joinAllMs = joinWatch.elapsedMilliseconds;
  final joinLags = [...lags];
  final joinSaves = saves;
  final joinSaveMs = saveMicros ~/ 1000;
  final present = joinReports.fold<int>(0, (n, r) => n + (r['count']! as int));
  final failures = <String, int>{};
  for (final report in joinReports) {
    for (final failure in (report['failures']! as List).cast<String>()) {
      failures[failure] = (failures[failure] ?? 0) + 1;
    }
  }
  final emits = <String, int>{};
  var messages = 0;
  final counter = engine.stream.listen((_) => messages++);

  engine.add(const StartGameEvent());
  lags.clear();
  for (var i = 0; i < _questions; i++) {
    emits['q$i'] = DateTime.now().microsecondsSinceEpoch;
    engine.add(StartRoundEvent('q$i'));
    await Future<void>.delayed(Duration.zero);
    if (engine.state.game.round.question?.id != 'q$i') {
      throw StateError('q$i did not start: ${engine.state.notice}');
    }
    final deadline = DateTime.now().add(const Duration(seconds: 8));
    while (engine.state.game.round.answers.length < present &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    engine.add(const RevealRoundEvent());
    await Future<void>.delayed(const Duration(milliseconds: 300));
    engine.add(const CloseRoundEvent());
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  final snapshotBytes = GameSnapshotMessage(
    guestSnapshotOf(engine.state.game, title: 'Lasttest'),
  ).encode().length;
  emits['buzz'] = DateTime.now().microsecondsSinceEpoch;
  engine.add(const StartRoundEvent('buzz'));
  // Every device measures its clock and reports ready, then the buzzer opens
  // (#231).
  final released = await engine.stream
      .firstWhere((s) => s.game.round.release?.opensAtMicros != null)
      .timeout(const Duration(seconds: 10));
  final opensAt = released.game.round.release!.opensAtMicros!;
  final readyMs =
      (opensAt -
          engine.buzzerLead.inMicroseconds -
          released.game.round.startedAtHostMicros!) ~/
      1000;
  final notReady = released.game.round.release!.missingPlayerIds.length;
  emits['buzz'] = DateTime.now().microsecondsSinceEpoch;
  await Future<void>.delayed(engine.buzzerLead);
  await Future<void>.delayed(Duration(milliseconds: 2500 + players * 10));
  final gameLags = [...lags];
  final queue = [
    for (final press in engine.state.game.round.buzzerQueue)
      engine.state.game.players[press.playerId]!.name,
  ];
  final round = engine.state.game.round;
  // Rule 3: the queue follows the calculated host timestamps, whatever
  // order the presses arrived in.
  final stamps = [
    for (final press in round.buzzerQueue) press.hostTimestampMicros,
  ];
  final sortedByStamp = [
    for (var i = 1; i < stamps.length; i++) stamps[i - 1] <= stamps[i],
  ].every((ok) => ok);
  // How late a press came against its planned instant (load on devices).
  int plannedOffset(String playerId) =>
      int.parse(engine.state.game.players[playerId]!.name.substring(1)) * 10000;
  final lateness = [
    for (final press in round.buzzerQueue)
      press.hostTimestampMicros -
          (opensAt + 1500000 + plannedOffset(press.playerId)),
  ]..sort();
  // The logs of all devices (#227), as at the end of a game.
  int? logsMillis;
  var logEntries = 0;
  var logsComplete = 0;
  if (diagnostics != null) {
    engine.add(const EndRoundEvent());
    await Future<void>.delayed(const Duration(milliseconds: 500));
    final watch = Stopwatch()..start();
    diagnostics.collect();
    while (diagnostics.devices.any((device) => device.asked) &&
        watch.elapsed < const Duration(minutes: 1)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    logsMillis = watch.elapsedMilliseconds;
    for (final device in diagnostics.devices) {
      if (device.status == DiagnosticDeviceStatus.complete) logsComplete++;
      for (final log in device.logs.values) {
        logEntries += log.entries.length;
      }
    }
  }
  engine.add(const FinishQuizEvent(early: true));
  final parts = await results.timeout(const Duration(minutes: 5));
  final result = {
    for (final key in const [
      'joinMs',
      'joinAttempts',
      'queued',
      'dropped',
      'arrivals',
      'seenOnlyClosed',
    ])
      key: [for (final part in parts) ...((part[key] ?? const []) as List)],
  };
  sampler.cancel();
  lagTimer.cancel();
  await counter.cancel();
  for (final process in processes) {
    await process.exitCode;
  }
  await events.close();
  await server.stop();
  await relayServer?.close();
  await logs.cancel();
  await saving?.close();
  await engine.close();
  try {
    await recoveryDirectory?.delete(recursive: true);
  } on FileSystemException {
    // A leftover in the temporary folder is harmless.
  }

  final latencies = <int>[];
  final buzzLatencies = <int>[];
  // The last question carries the longest history: where growth shows.
  final lastLatencies = <int>[];
  for (final arrival in result['arrivals']!.cast<Map>()) {
    final emitted = emits[arrival['question']];
    if (emitted == null) continue;
    final ms = ((arrival['atMicros']! as int) - emitted) ~/ 1000;
    (arrival['question'] == 'buzz' ? buzzLatencies : latencies).add(ms);
    if (arrival['question'] == 'q${_questions - 1}') lastLatencies.add(ms);
  }

  final joins = result['joinMs']!.cast<int>();
  final tries = result['joinAttempts']!.cast<int>();
  final perQuestion = <String, int>{};
  for (final arrival in result['arrivals']!.cast<Map>()) {
    final id = arrival['question']! as String;
    perQuestion[id] = (perQuestion[id] ?? 0) + 1;
  }
  return {
    'players': players,
    'logs': diagnostics == null
        ? null
        : {'complete': logsComplete, 'entries': logEntries, 'ms': logsMillis},
    'mode': stampede ? 'stampede' : 'ramp',
    'joinAttemptsAllowed': attempts ?? 'client default',
    'joined': present,
    'joinFailed': players - present,
    'joinFailures': failures,
    'roomFullRefusals': roomFull,
    'joinAllMs': joinAllMs,
    'joinP50Ms': _percentile(joins, .5),
    'joinP95Ms': _percentile(joins, .95),
    'joinMaxMs': _percentile(joins, 1),
    'joinsWithRetry': tries.where((n) => n > 1).length,
    'joinsQueued': result['queued']!.cast<int>().where((n) => n > 0).length,
    'hostJoinSpanMs': firstSocketAt == null || lastJoinAt == null
        ? -1
        : (lastJoinAt! - firstSocketAt!) ~/ 1000,
    'recovery': recovery,
    'joinLine': joinLine,
    'way': sealed
        ? 'encrypted relay'
        : relay
        ? 'relay'
        : 'local network',
    'simulatedSaveDelayMs': saveDelay.inMilliseconds,
    'savesWhileJoining': joinSaves,
    'saveMsWhileJoining': joinSaveMs,
    'saves': saves,
    'saveMeanMs': saves == 0 ? -1 : saveMicros ~/ saves ~/ 1000,
    'saveMaxMs': slowestSaveMicros ~/ 1000,
    'hostLoopLagJoinP99Ms': _percentile(joinLags, .99) ~/ 1000,
    'hostLoopLagJoinMaxMs': _percentile(joinLags, 1) ~/ 1000,
    'hostLoopLagGameMaxMs': _percentile(gameLags, 1) ~/ 1000,
    'droppedDuringGame': result['dropped']!.length,
    'droppedExamples': result['dropped']!.take(3).toList(),
    'questionsSeenOnlyClosed': {
      for (final id in result['seenOnlyClosed']!.toSet())
        id: result['seenOnlyClosed']!.where((other) => other == id).length,
    },
    'arrivalsPerQuestion': perQuestion,
    'snapshotP50Ms': _percentile(latencies, .5),
    'snapshotP95Ms': _percentile(latencies, .95),
    'snapshotP99Ms': _percentile(latencies, .99),
    'snapshotMaxMs': _percentile(latencies, 1),
    'questions': _questions,
    'lastQuestionP50Ms': _percentile(lastLatencies, .5),
    'lastQuestionMaxMs': _percentile(lastLatencies, 1),
    'snapshotsMissing': present * _questions - latencies.length,
    'snapshotBytes': snapshotBytes,
    'engineStates': messages,
    'buzzerReadyMs': readyMs,
    'buzzerNotReady': notReady,
    'buzzerPresses': queue.length,
    'buzzerSortedByHostTimestamp': queue.isNotEmpty && sortedByStamp,
    'buzzerLatenessP50Ms': lateness.isEmpty
        ? -1
        : lateness[lateness.length ~/ 2] ~/ 1000,
    'buzzerLatenessMaxMs': lateness.isEmpty ? -1 : lateness.last ~/ 1000,
    'hostMaxRssMb': maxRss ~/ (1024 * 1024),
  };
}

Future<void> main(List<String> args) async {
  String? option(String name) {
    for (final arg in args) {
      if (arg.startsWith('--$name=')) return arg.substring(name.length + 3);
    }
    return null;
  }

  final stampede = args.contains('--stampede');
  final recovery = !args.contains('--no-recovery');
  final joinLine = !args.contains('--no-join-line');
  final sealed = args.contains('--sealed');
  final relay = sealed || args.contains('--relay');
  final attempts = int.tryParse(option('attempts') ?? '');
  final repeat = int.tryParse(option('repeat') ?? '') ?? 1;
  final saveDelay = Duration(
    milliseconds: int.tryParse(option('save-delay-ms') ?? '') ?? 0,
  );
  final out = option('out') ?? 'load';
  _questions = int.tryParse(option('questions') ?? '') ?? _questions;
  _perProcess = int.tryParse(option('per-process') ?? '') ?? _perProcess;
  final numbers = args.where((a) => !a.startsWith('--')).map(int.parse);
  final sizes = numbers.isEmpty
      ? [10, 25, 50, 100, 150, 200, 300, 500]
      : numbers.toList();
  if (sizes.any((n) => n < 1 || n > _largestStep)) {
    stderr.writeln('Players must be 1..$_largestStep.');
    exit(64);
  }
  final clientCommand = await _clientCommand();
  final results = <Object?>[];
  for (final players in sizes) {
    for (var run = 1; run <= repeat; run++) {
      stdout.writeln(
        '$players players${stampede ? ' (stampede)' : ''}, run $run …',
      );
      final result = await stage(
        players,
        clientCommand: clientCommand,
        stampede: stampede,
        recovery: recovery,
        joinLine: joinLine,
        relay: relay,
        sealed: sealed,
        collectLogs: !args.contains('--no-logs'),
        saveDelay: saveDelay,
        attempts: attempts,
      );
      stdout.writeln(jsonEncode(result));
      results.add({'run': run, ...result});
    }
  }
  File('docs/benchmarks/$out.json')
    ..createSync(recursive: true)
    ..writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert({'date': DateTime.now().toIso8601String(), 'machine': '${Platform.operatingSystemVersion}, ${Platform.numberOfProcessors} threads', 'dart': Platform.version, 'setup': 'Host (EmbeddedServer + engine) in this process, players in processes of $_perProcess on the same machine, loopback network', 'results': results})}\n',
    );
  exit(0);
}
