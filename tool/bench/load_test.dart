/// Load test of the embedded host (#121): a real `EmbeddedServer` with a
/// real engine, the players in separate processes (`load_clients.dart`, 25
/// each), so the memory measured is the host's and the generator keeps up.
///
/// ```text
/// dart run tool/bench/load_test.dart [players ...]   (default 10 25 50 100 200)
/// ```
/// Writes `docs/benchmarks/load.json`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:quizmo/backend/embedded_server.dart';
import 'package:quizmo/core/data/game_protocol_builder.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/protocol/messages.dart';

const _questions = 5;

Future<Map<String, Object?>> stage(int players) async {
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
  final engine = QuizEngineBloc(questionBank: bank, autoContinueBuzzer: false);
  final server = EmbeddedServer(engine: engine, serverName: 'Lasttest');
  final logs = server.logs.listen((entry) {
    if (Platform.environment['QUIZMO_LOAD_LOG'] == '1') {
      stderr.writeln('host: ${entry.message}');
    }
  });
  final endpoint = await server.start(port: 0);
  final uri = Uri.parse('http://127.0.0.1:${endpoint.port}');
  var maxRss = ProcessInfo.currentRss;
  final sampler = Timer.periodic(const Duration(milliseconds: 100), (_) {
    if (ProcessInfo.currentRss > maxRss) maxRss = ProcessInfo.currentRss;
  });
  const perProcess = 25;
  final processes = <Process>[];
  final events = StreamController<Map<String, Object?>>.broadcast();
  for (var first = 0; first < players; first += perProcess) {
    final process = await Process.start(Platform.resolvedExecutable, [
      'run',
      'tool/bench/load_clients.dart',
      '$uri',
      '${players - first < perProcess ? players - first : perProcess}',
      '$first',
      Platform.environment['QUIZMO_JOIN_GAP_MS'] ?? '100',
    ]);
    processes.add(process);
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
      .drain<void>();
  final results = events.stream
      .where((m) => m['event'] == 'result')
      .take(processes.length)
      .toList();
  final joinWatch = Stopwatch()..start();
  await joined.timeout(const Duration(minutes: 3));
  final joinAllMs = joinWatch.elapsedMilliseconds;
  final emits = <String, int>{};
  var messages = 0;
  final counter = engine.stream.listen((_) => messages++);

  engine.add(const StartGameEvent());
  for (var i = 0; i < _questions; i++) {
    emits['q$i'] = DateTime.now().microsecondsSinceEpoch;
    engine.add(StartRoundEvent('q$i'));
    await Future<void>.delayed(Duration.zero);
    if (engine.state.game.round.question?.id != 'q$i') {
      throw StateError('q$i did not start: ${engine.state.notice}');
    }
    final deadline = DateTime.now().add(const Duration(seconds: 8));
    while (engine.state.game.round.answers.length < players &&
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
  await Future<void>.delayed(Duration(milliseconds: 2500 + players * 10));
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
          (round.startedAtHostMicros! +
              1500000 +
              plannedOffset(press.playerId)),
  ]..sort();
  engine.add(const FinishQuizEvent(early: true));
  final parts = await results.timeout(const Duration(minutes: 3));
  final result = {
    'joinMs': [for (final part in parts) ...(part['joinMs']! as List)],
    'arrivals': [for (final part in parts) ...(part['arrivals']! as List)],
  };
  sampler.cancel();
  await counter.cancel();
  for (final process in processes) {
    await process.exitCode;
  }
  await events.close();
  await server.stop();
  await logs.cancel();
  await engine.close();

  final latencies = <int>[];
  final buzzLatencies = <int>[];
  for (final arrival in result['arrivals']!.cast<Map>()) {
    final emitted = emits[arrival['question']];
    if (emitted == null) continue;
    final ms = ((arrival['atMicros']! as int) - emitted) ~/ 1000;
    (arrival['question'] == 'buzz' ? buzzLatencies : latencies).add(ms);
  }
  int pct(List<int> values, double p) {
    if (values.isEmpty) return -1;
    final sorted = [...values]..sort();
    return sorted[((sorted.length - 1) * p).round()];
  }

  final joins = result['joinMs']!.cast<int>();
  final perQuestion = <String, int>{};
  for (final arrival in result['arrivals']!.cast<Map>()) {
    final id = arrival['question']! as String;
    perQuestion[id] = (perQuestion[id] ?? 0) + 1;
  }
  return {
    'arrivalsPerQuestion': perQuestion,
    'players': players,
    'joinAllMs': joinAllMs,
    'joinP50Ms': pct(joins, .5),
    'joinP95Ms': pct(joins, .95),
    'snapshotP50Ms': pct(latencies, .5),
    'snapshotP95Ms': pct(latencies, .95),
    'snapshotP99Ms': pct(latencies, .99),
    'snapshotMaxMs': pct(latencies, 1),
    'snapshotsMissing': players * _questions - latencies.length,
    'snapshotBytes': snapshotBytes,
    'engineStates': messages,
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
  final sizes = args.isEmpty ? [10, 25, 50, 100, 200] : args.map(int.parse);
  final results = <Object?>[];
  for (final players in sizes) {
    stdout.writeln('$players players …');
    final result = await stage(players);
    stdout.writeln(jsonEncode(result));
    results.add(result);
  }
  File('docs/benchmarks/load.json')
    ..createSync(recursive: true)
    ..writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert({'date': DateTime.now().toIso8601String(), 'machine': '${Platform.operatingSystemVersion}, ${Platform.numberOfProcessors} threads', 'setup': 'Host (EmbeddedServer + engine) and players in two processes on the same machine, loopback network', 'results': results})}\n',
    );
  exit(0);
}
