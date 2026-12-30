/// Player devices of the load test (#121, #152): [count] headless players in
/// one process, built on the real client (`core/net`). They join, answer
/// every multiple choice question after a random pause while sending drafts
/// every 300 ms, and press the buzzer at host instants spaced 10 ms apart, so
/// the host can check that the order follows `calculatedHostTimestamp`.
///
/// ```text
/// dart run tool/bench/load_clients.dart <host uri> <count> [first number]
///     [join gap ms] [stampede: 0|1] [join attempts]
/// ```
/// With `stampede` the process says `ready`, waits for `go <epoch micros>` on
/// stdin and lets every player join at that instant (all processes of a run
/// get the same one). `join attempts` is how often a device tries before it
/// gives up (1 = no retry, the client's own default otherwise).
///
/// Prints JSON lines: `joined` (who got in, who gave up and why) and at the
/// end `result` (join times and snapshot arrival times).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:quizmo/core/diagnostics/diagnostic_log.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/quiz_client.dart';
import 'package:quizmo/core/net/room_keys.dart';

Future<void> main(List<String> args) async {
  final host = Uri.parse(args[0]);
  // An encrypted room of the relay (`load_test.dart --sealed`).
  if (Platform.environment['QUIZMO_LOAD_KEY'] case final key?) {
    RoomKeys.use(host, base64Decode(key));
  }
  final count = int.parse(args[1]);
  // Player numbers of this process start here (several processes share the
  // load, so the generator never becomes the bottleneck).
  final offset = args.length > 2 ? int.parse(args[2]) : 0;
  final stampede = args.length > 4 && args[4] == '1';
  final attempts = args.length > 5 ? int.tryParse(args[5]) : null;
  final random = math.Random(7 + offset);
  final joinMs = <int>[];
  final joinAttempts = <int>[];
  final queued = <int>[];
  final failures = <String>[];
  final dropped = <String>[];
  final arrivals = <Map<String, Object?>>[];
  final lateSeen = <String>{};
  final clients = <QuizClient>[];
  final finished = Completer<void>();
  var joinedClients = 0;
  var finishedClients = 0;

  Future<void> player(int index) async {
    final client = QuizClient(baseUri: host, log: DiagnosticLog());
    clients.add(client);
    final watch = Stopwatch()..start();
    var positions = 0;
    final queue = client.joinQueue.listen((position) {
      if (position != null) positions++;
    });
    try {
      await client.connect(
        name: 'P${(offset + index).toString().padLeft(3, '0')}',
        joinAttempts: attempts ?? QuizClient.defaultJoinAttempts,
      );
    } on Object catch (error) {
      // Counted, never fatal: the stage reports who did not get in.
      final text = '$error'.replaceAll(RegExp(r'\s+'), ' ');
      failures.add(
        '${error.runtimeType}: ${text.length > 120 ? text.substring(0, 120) : text}',
      );
      unawaited(queue.cancel());
      return;
    }
    unawaited(queue.cancel());
    joinMs.add(watch.elapsedMilliseconds);
    joinAttempts.add(client.joinAttempts);
    queued.add(positions);
    joinedClients++;
    final seen = <String>{};
    Timer? drafts;
    var done = false;
    void finish() {
      if (done) return;
      done = true;
      drafts?.cancel();
      if (++finishedClients == joinedClients && !finished.isCompleted) {
        finished.complete();
      }
    }

    // A device that loses the host during the game is counted, and the
    // stage goes on without it.
    client.statuses.listen((status) {
      if (status == QuizClientStatus.connected || done) return;
      dropped.add('P${offset + index}: $status ${client.lastError ?? ''}');
      finish();
    });
    client.games.listen((game) {
      final round = game.round;
      final question = round.question;
      if (game.isFinished) {
        finish();
        return;
      }
      if (done) return;
      if (question != null && !round.status.acceptsInput) {
        // Seen only after it closed: the device lagged behind, or the open
        // question never reached it.
        lateSeen.add(question.id);
      }
      if (question == null || !round.status.acceptsInput) return;
      // A buzzer counts from the moment it opens (#231).
      if (round.release?.isWaiting ?? false) return;
      final key = '${question.id}@${round.startedAtHostMicros}';
      if (!seen.add(key)) return;
      arrivals.add({
        'client': offset + index,
        'question': question.id,
        'atMicros': DateTime.now().microsecondsSinceEpoch,
      });
      final started = round.startedAtHostMicros!;
      switch (question) {
        case MultipleChoiceQuestion(:final options):
          var typed = 0;
          drafts?.cancel();
          drafts = Timer.periodic(const Duration(milliseconds: 300), (_) {
            client.sendDraft(
              questionId: question.id,
              roundStartedAt: started,
              changedAtMicros: DateTime.now().microsecondsSinceEpoch,
              content: MultipleChoiceAnswer(
                playerId: client.playerId!,
                questionId: question.id,
                clientTimestampMicros: DateTime.now().microsecondsSinceEpoch,
                clockOffsetMicros: client.clock.clockOffsetMicros,
                optionId: options[typed++ % options.length].id,
              ),
            );
          });
          Timer(Duration(milliseconds: 200 + random.nextInt(1800)), () {
            drafts?.cancel();
            client.submitChoice(
              questionId: question.id,
              optionId: options[random.nextInt(options.length)].id,
            );
          });
        case BuzzerQuestion():
          // Every player presses at its own host instant: 1.5 s after the
          // buzzer opened, 10 ms apart, in index order.
          final opened = round.release?.opensAtMicros ?? started;
          final target = opened + 1500000 + (offset + index) * 10000;
          Future<void> press() async {
            while (client.hostNowMicros < target) {
              final wait = target - client.hostNowMicros;
              await Future<void>.delayed(
                Duration(microseconds: wait > 2000 ? wait - 1000 : 0),
              );
            }
            client.pressBuzzer(question.id);
          }
          unawaited(press());
        default:
          break;
      }
    });
  }

  final joins = <Future<void>>[];
  if (stampede) {
    // Everybody at the same instant, in every process: the worst case of a
    // room whose link is shown to all guests at once.
    stdout.writeln(jsonEncode({'event': 'ready'}));
    final go = await stdin
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .firstWhere((line) => line.startsWith('go '));
    final at = int.parse(go.substring(3));
    final wait = at - DateTime.now().microsecondsSinceEpoch;
    if (wait > 0) await Future<void>.delayed(Duration(microseconds: wait));
    for (var i = 0; i < count; i++) {
      joins.add(player(i));
    }
  } else {
    // A room filling up: all processes together let 10 players join per
    // second (process k starts after the players of the processes before).
    final joinGap = Duration(
      milliseconds: int.parse(args.length > 3 ? args[3] : '100'),
    );
    await Future<void>.delayed(joinGap * offset);
    for (var i = 0; i < count; i++) {
      joins.add(player(i));
      await Future<void>.delayed(joinGap);
    }
  }
  await Future.wait(joins);
  stdout.writeln(
    jsonEncode({
      'event': 'joined',
      'count': joinedClients,
      'failures': failures,
    }),
  );
  if (joinedClients > 0) {
    await finished.future.timeout(const Duration(minutes: 5));
  }
  stdout.writeln(
    jsonEncode({
      'event': 'result',
      'joinMs': joinMs,
      'joinAttempts': joinAttempts,
      'queued': queued,
      'dropped': dropped,
      'arrivals': arrivals,
      'seenOnlyClosed': lateSeen.difference({
        for (final arrival in arrivals) arrival['question'],
      }).toList(),
    }),
  );
  for (final client in clients) {
    await client.dispose();
  }
  exit(0);
}
