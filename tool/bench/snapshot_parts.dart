/// What a guest snapshot weighs and costs in a large room (#152).
///
/// ```text
/// dart run tool/bench/snapshot_parts.dart [--questions=N] [--out=NAME] [players ...]
///     players      default 100 200 300 500
///     --questions  answered multiple-choice questions before measuring
///                  (default 20)
///     --out=NAME   writes docs/benchmarks/NAME.json (default snapshot-costs)
/// ```
/// Builds a real engine with the given number of players (solo), plays the
/// questions and measures the snapshot a guest receives at the reveal of the
/// last one: the size of every top-level field, the frame with and without
/// the roster (roster deltas), the time to encode it once on the host and to
/// decode it on a device, and what `permessage-deflate` would save and cost
/// (the host compresses every frame once per connection), and what a relay
/// host sends up per broadcast with and without fan-out.
library;

import 'dart:convert';
import 'dart:io';

import 'package:quizmo/core/data/game_protocol_builder.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/engine/scoring_rules.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/protocol/messages.dart';

const _epoch = 1700000000000000;
const _repeat = 25;

Future<void> main(List<String> args) async {
  String? option(String name) {
    for (final arg in args) {
      if (arg.startsWith('--$name=')) return arg.substring(name.length + 3);
    }
    return null;
  }

  final questions = int.tryParse(option('questions') ?? '') ?? 20;
  final out = option('out') ?? 'snapshot-costs';
  final numbers = args.where((a) => !a.startsWith('--')).map(int.parse);
  final steps = numbers.isEmpty ? [100, 200, 300, 500] : numbers.toList();
  final results = <Object?>[];
  for (final players in steps) {
    final result = await _measure(players, questions: questions);
    stdout.writeln(jsonEncode(result));
    results.add(result);
  }
  File('docs/benchmarks/$out.json')
    ..createSync(recursive: true)
    ..writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert({'date': DateTime.now().toIso8601String(), 'machine': '${Platform.operatingSystemVersion}, ${Platform.numberOfProcessors} threads', 'dart': Platform.version, 'questions': questions, 'results': results})}\n',
    );
}

/// Median run time of [work] in microseconds.
int _median(void Function() work) {
  for (var i = 0; i < 3; i++) {
    work();
  }
  final times = <int>[];
  for (var i = 0; i < _repeat; i++) {
    final watch = Stopwatch()..start();
    work();
    times.add(watch.elapsedMicroseconds);
  }
  times.sort();
  return times[times.length ~/ 2];
}

Future<Map<String, Object?>> _measure(
  int count, {
  required int questions,
}) async {
  final bank = [
    for (var q = 0; q <= questions; q++)
      MultipleChoiceQuestion(
        id: 'q$q',
        prompt: 'Question $q with a prompt of ordinary length?',
        options: const [
          AnswerOption(id: 'a', label: 'First option'),
          AnswerOption(id: 'b', label: 'Second option'),
          AnswerOption(id: 'c', label: 'Third option'),
          AnswerOption(id: 'd', label: 'Fourth option'),
        ],
        correctOptionId: 'b',
        scoringRule: const FixedPointsRule(correctPoints: 10),
      ),
  ];
  var now = _epoch;
  final engine = QuizEngineBloc(
    questionBank: bank,
    answerCountdown: Duration.zero,
    now: () => now,
  );
  Future<void> send(QuizEngineEvent event) async {
    engine.add(event);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
  }

  String id(int p) => 'player-$p-${(p * 7919).toRadixString(16)}';
  await send(const StartGameEvent());
  for (var p = 0; p < count; p++) {
    await send(
      PlayerJoinedEvent(
        Player(
          id: id(p),
          name: 'Spieler Nummer $p',
          clockOffsetMicros: 1234567,
          roundTripMicros: 23456,
        ),
      ),
    );
  }
  for (var q = 0; q < questions; q++) {
    await send(StartRoundEvent('q$q'));
    for (var p = 0; p < count; p++) {
      now += 1000;
      await send(
        SubmitAnswerEvent(
          MultipleChoiceAnswer(
            playerId: id(p),
            questionId: 'q$q',
            clientTimestampMicros: now,
            clockOffsetMicros: 0,
            optionId: p.isEven ? 'b' : 'c',
          ),
        ),
      );
    }
    await send(const EndRoundEvent());
  }
  final host = engine.state.game;

  // While answers come in: what one more answer changes in the guest game,
  // the frame a delta client gets instead of the whole game.
  await send(StartRoundEvent('q$questions'));
  Map<String, String> fieldsNow() => {
    for (final MapEntry(:key, :value) in guestSnapshotOf(
      engine.state.game,
      title: 'Quiz',
    ).copyWith(players: const {}).toJson().entries)
      key: jsonEncode(value),
  };
  final beforeAnswer = fieldsNow();
  now += 1000;
  await send(
    SubmitAnswerEvent(
      MultipleChoiceAnswer(
        playerId: id(0),
        questionId: 'q$questions',
        clientTimestampMicros: now,
        clockOffsetMicros: 0,
        optionId: 'b',
      ),
    ),
  );
  final afterAnswer = fieldsNow();
  final answeringFull = guestSnapshotOf(engine.state.game, title: 'Quiz');
  await engine.close();
  final changedFields = [
    for (final MapEntry(:key, :value) in afterAnswer.entries)
      if (beforeAnswer[key] != value) '"$key":$value',
  ];

  final guest = guestSnapshotOf(host, title: 'Quiz');
  final parts = {
    for (final MapEntry(:key, :value) in guest.toJson().entries)
      key: utf8.encode(jsonEncode(value)).length,
  }..removeWhere((_, bytes) => bytes < 512);
  final frame = GameSnapshotMessage(guest).encode();
  // The frame before 1.9.0: every guest got the whole score history.
  final frameBefore = GameSnapshotMessage(guest.copyWith(scores: host.scores))
      .encode();
  final slim = GameSnapshotMessage(
    guest.copyWith(players: const {}),
    roster: const RosterDelta(revision: 2, base: 1),
  ).encode();
  final bytes = utf8.encode(frame);
  // Relay hosting: what the host sends up per broadcast. Before, one
  // wrapped frame per guest with the whole game (and roster); now the
  // game without roster once and every guest's own part.
  final guestIds = [for (var p = 0; p < count; p++) 'g$p'];
  const tail = ',"answers":{"own":null},"roster":{"revision":2,"base":1}}';
  String relayBefore() => [
    for (final guestId in guestIds)
      jsonEncode({'type': 'frame', 'id': guestId, 'data': frameBefore}),
  ].join();
  final slimGame = jsonEncode(guest.copyWith(players: const {}).toJson());
  String relayAfter() => jsonEncode({
    'type': 'spliced',
    'shared': slimGame,
    'frames': [
      for (final guestId in guestIds)
        [guestId, '{"type":"snapshot","game":', tail],
    ],
  });
  int deflated(int level) =>
      ZLibCodec(raw: true, level: level).encode(bytes).length;
  return {
    'players': count,
    'hostHistoryEntries': host.scores.history.length,
    'guestHistoryEntries': guest.scores.history.length,
    'frameBytesBefore': utf8.encode(frameBefore).length,
    'frameBytes': bytes.length,
    'frameWithoutRosterBytes': utf8.encode(slim).length,
    'answeringFrameBytes': utf8
        .encode(GameSnapshotMessage(answeringFull).encode())
        .length,
    'answeringDeltaBytes': utf8.encode('{${changedFields.join(',')}}').length,
    'answeringChangedFields': [
      for (final field in changedFields)
        field.substring(1, field.indexOf('"', 1)),
    ],
    'partsBytes': parts,
    'encodeOnceUs': _median(() => jsonEncode(guest.toJson())),
    'decodeOnDeviceUs': _median(
      () => ServerMessage.decode(frame) as GameSnapshotMessage,
    ),
    'relayHostBytesBefore': utf8.encode(relayBefore()).length,
    'relayHostBytesAfter': utf8.encode(relayAfter()).length,
    'relayHostEncodeBeforeUs': _median(relayBefore),
    'relayHostEncodeAfterUs': _median(relayAfter),
    'deflate1Bytes': deflated(1),
    'deflate1Us': _median(() => ZLibCodec(raw: true, level: 1).encode(bytes)),
    'deflate6Bytes': deflated(6),
    'deflate6Us': _median(() => ZLibCodec(raw: true, level: 6).encode(bytes)),
  };
}
