/// A room whose state changes faster than the host can save it (#152: large
/// rooms have large save files) must still get its snapshots. Before, every
/// snapshot waited for its save and was dropped when a newer change had come
/// meanwhile: as long as the room stayed busy, nobody saw anything.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/backend/handlers/socket_handlers.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/protocol/messages.dart';

void main() {
  test('snapshots keep coming while changes outrun the saves', () async {
    final engine = QuizEngineBloc();
    final hub = SocketHub(engine: engine, serverName: 'Host');
    final input = StreamController<dynamic>();
    final received = <ServerMessage>[];
    hub.attach(
      stream: input.stream,
      send: (frame) => received.add(ServerMessage.decode(frame)),
      close: () async {},
    );
    addTearDown(() async {
      await input.close();
      await hub.close();
      await engine.close();
    });
    input.add(const WatchRequest().encode());
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (!received.any((m) => m is WatchAcceptedMessage)) {
      if (DateTime.now().isAfter(deadline)) fail('The TV was not accepted.');
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));

    // Every save takes 150 ms; one at a time, callers share the next one.
    Future<void>? running;
    Future<void>? next;
    Future<void> run() {
      late final Future<void> mine;
      return mine = running =
          Future<void>.delayed(const Duration(milliseconds: 150)).whenComplete(
            () {
              if (identical(running, mine)) running = null;
            },
          );
    }

    engine.persistRecovery = () {
      if (running == null) return run();
      return next ??= running!.then((_) {
        next = null;
        return run();
      });
    };

    int snapshots() => received.whereType<GameSnapshotMessage>().length;
    final before = snapshots();
    // Two seconds with a change every 30 ms.
    var sounds = false;
    final watch = Stopwatch()..start();
    while (watch.elapsedMilliseconds < 2000) {
      engine.add(SetTvSoundsEvent(sounds = !sounds));
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    final during = snapshots() - before;
    // One per save would be about thirteen; none at all was the bug.
    expect(during, greaterThanOrEqualTo(5));

    // And the last word is the last state.
    await Future<void>.delayed(const Duration(milliseconds: 600));
    final last = received.whereType<GameSnapshotMessage>().last;
    expect(last.game.tvSounds, engine.state.game.tvSounds);
  });
}
