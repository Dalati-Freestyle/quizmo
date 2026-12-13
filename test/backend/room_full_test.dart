/// A full room says so (#121): beyond `SocketHub.maxConnections` a device
/// gets a readable refusal instead of a silently dropped connection.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/backend/handlers/socket_handlers.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/protocol/messages.dart';

void main() {
  test('the device beyond the limit learns that the room is full', () async {
    final engine = QuizEngineBloc();
    final hub = SocketHub(engine: engine, serverName: 'Host');
    final inputs = <StreamController<dynamic>>[];
    final refused = <ServerMessage>[];
    var closed = 0;
    for (var i = 0; i <= SocketHub.maxConnections; i++) {
      final input = StreamController<dynamic>();
      inputs.add(input);
      final last = i == SocketHub.maxConnections;
      hub.attach(
        stream: input.stream,
        send: (frame) {
          if (last) refused.add(ServerMessage.decode(frame));
        },
        close: () async {
          if (last) closed++;
        },
      );
    }
    expect(hub.connectionCount, SocketHub.maxConnections);
    expect(closed, 1);
    expect(
      refused.whereType<ProtocolErrorMessage>().single.code,
      'roomFull',
    );
    // The refused stream was never listened to: closing it never completes.
    for (final input in inputs.take(SocketHub.maxConnections)) {
      await input.close();
    }
    unawaited(inputs.last.close());
    await hub.close();
    await engine.close();
  });
}
