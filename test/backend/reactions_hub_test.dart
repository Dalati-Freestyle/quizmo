/// Live reactions (#106, #131): anonymous bundles go to the TVs and, since
/// 1.8.1, to every player as well.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/backend/handlers/socket_handlers.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/protocol/messages.dart';

class _Peer {
  _Peer(SocketHub hub) {
    hub.attach(
      stream: input.stream,
      send: (frame) => messages.add(ServerMessage.decode(frame)),
      close: () async {},
    );
  }
  final input = StreamController<dynamic>();
  final messages = <ServerMessage>[];
  Future<void> send(ClientMessage message) async {
    input.add(message.encode());
    await pumpEventQueue();
  }

  List<Reaction> get reactions => [
    for (final message in messages.whereType<ReactionsMessage>())
      ...message.reactions,
  ];
}

void main() {
  test('players and TVs see the reactions, without names', () async {
    final engine = QuizEngineBloc();
    addTearDown(engine.close);
    final hub = SocketHub(engine: engine, serverName: 'Host');
    final tv = _Peer(hub);
    final ada = _Peer(hub);
    final bob = _Peer(hub);
    final stranger = _Peer(hub);
    addTearDown(() async {
      for (final peer in [tv, ada, bob, stranger]) {
        await peer.input.close();
      }
      await hub.close();
    });
    await tv.send(const WatchRequest());
    await ada.send(const JoinRequest(name: 'Ada'));
    await bob.send(const JoinRequest(name: 'Bob'));

    await ada.send(const ReactionMessage(Reaction.clap));
    await Future<void>.delayed(
      SocketHub.reactionInterval + const Duration(milliseconds: 100),
    );
    await pumpEventQueue();

    expect(tv.reactions, [Reaction.clap]);
    // The sender sees the own reaction too, the others see it anonymously.
    expect(ada.reactions, [Reaction.clap]);
    expect(bob.reactions, [Reaction.clap]);
    // A connection that never joined gets nothing.
    expect(stranger.reactions, isEmpty);
    for (final message in bob.messages.whereType<ReactionsMessage>()) {
      expect(message.encode(), isNot(contains('Ada')));
    }
  });
}
