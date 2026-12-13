/// Player devices of the load test (#121): [count] headless players in one
/// process, built on the real client (`core/net`). They join, answer every
/// multiple choice question after a random pause while sending drafts every
/// 300 ms, and press the buzzer at host instants spaced 10 ms apart, so the
/// host can check that the order follows `calculatedHostTimestamp`.
///
/// ```text
/// dart run tool/bench/load_clients.dart <host uri> <count> [first number]
/// ```
/// Prints one JSON line at the end: join times and snapshot arrival times.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/quiz_client.dart';

Future<void> main(List<String> args) async {
  final host = Uri.parse(args[0]);
  final count = int.parse(args[1]);
  // Player numbers of this process start here (several processes share the
  // load, so the generator never becomes the bottleneck).
  final offset = args.length > 2 ? int.parse(args[2]) : 0;
  final random = math.Random(7);
  final joinMs = <int>[];
  final arrivals = <Map<String, Object?>>[];
  final clients = <QuizClient>[];
  final finished = Completer<void>();
  var finishedClients = 0;

  Future<void> player(int index) async {
    final client = QuizClient(baseUri: host);
    clients.add(client);
    final watch = Stopwatch()..start();
    await client.connect(
      name: 'P${(offset + index).toString().padLeft(3, '0')}',
    );
    joinMs.add(watch.elapsedMilliseconds);
    final seen = <String>{};
    Timer? drafts;
    client.games.listen((game) {
      final round = game.round;
      final question = round.question;
      if (game.isFinished) {
        drafts?.cancel();
        if (++finishedClients == count && !finished.isCompleted) {
          finished.complete();
        }
        return;
      }
      if (question == null || !round.status.acceptsInput) return;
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
          // start, 10 ms apart, in index order.
          final target = started + 1500000 + (offset + index) * 10000;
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

  // A room filling up: all processes together let 10 players join per
  // second (process k starts after the players of the processes before).
  final joinGap = Duration(
    milliseconds: int.parse(args.length > 3 ? args[3] : '100'),
  );
  await Future<void>.delayed(joinGap * offset);
  final joins = <Future<void>>[];
  for (var i = 0; i < count; i++) {
    joins.add(player(i));
    await Future<void>.delayed(joinGap);
  }
  await Future.wait(joins);
  stdout.writeln(jsonEncode({'event': 'joined', 'count': count}));
  await finished.future.timeout(const Duration(minutes: 5));
  stdout.writeln(
    jsonEncode({'event': 'result', 'joinMs': joinMs, 'arrivals': arrivals}),
  );
  for (final client in clients) {
    await client.dispose();
  }
  exit(0);
}
