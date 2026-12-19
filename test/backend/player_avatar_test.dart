/// Own pictures of the players (#167) between device and host.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/backend/embedded_server.dart';
import 'package:quizmo/backend/handlers/media_handlers.dart';
import 'package:quizmo/backend/handlers/socket_handlers.dart';
import 'package:quizmo/backend/server_contract.dart';
import 'package:quizmo/core/engine/player_avatars.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/quiz_client.dart';
import 'package:quizmo/core/protocol/messages.dart';
import 'package:shelf/shelf.dart';

Uint8List jpeg({int side = 64, int shade = 80, bool exif = false}) {
  final image = img.Image(width: side, height: side)
    ..clear(img.ColorRgb8(shade, 120, 200));
  if (exif) image.exif.imageIfd['Make'] = 'Camera';
  return img.encodeJpg(image);
}

class _Peer {
  _Peer(SocketHub hub) {
    hub.attach(
      stream: input.stream,
      send: (frame) {
        frames.add(frame);
        messages.add(ServerMessage.decode(frame));
      },
      close: () async {},
    );
  }
  final input = StreamController<dynamic>();
  final frames = <String>[];
  final messages = <ServerMessage>[];
  Future<void> send(ClientMessage message) async {
    input.add(message.encode());
    await pumpEventQueue();
  }

  Future<void> picture(Uint8List? bytes) =>
      send(AvatarMessage(bytes == null ? null : base64Encode(bytes)));
  JoinAcceptedMessage get accepted =>
      messages.whereType<JoinAcceptedMessage>().last;
}

void main() {
  group('the host', () {
    late QuizEngineBloc engine;
    late SocketHub hub;
    final peers = <_Peer>[];
    final logs = <ServerLogEntry>[];
    _Peer peer() {
      final value = _Peer(hub);
      peers.add(value);
      return value;
    }

    Player ada() => engine.state.game.players.values.first;
    Response get(String id) => serveMedia(
      Request('GET', Uri.parse('http://localhost/api/media/$id')),
      id,
      engine,
    );

    setUp(() {
      logs.clear();
      engine = QuizEngineBloc();
      hub = SocketHub(engine: engine, serverName: 'Host', onLog: logs.add);
    });
    tearDown(() async {
      await hub.close();
      for (final p in peers) {
        await p.input.close();
      }
      peers.clear();
      await engine.close();
    });

    test('keeps the picture, snapshots carry its id only', () async {
      final a = peer();
      await a.send(const JoinRequest(name: 'Ada'));
      expect(a.accepted.avatars, isTrue);
      final bytes = jpeg();
      await a.picture(bytes);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      final id = ada().avatarId!;
      expect(get(id).statusCode, 200);
      expect(
        a.frames.any((frame) => frame.contains(base64Encode(bytes))),
        isFalse,
      );
      expect(a.frames.any((frame) => frame.contains(id)), isTrue);
      expect(logs.any((log) => log.message.contains(id)), isFalse);
      // Taking it back closes the route.
      await a.picture(null);
      expect(ada().avatarId, isNull);
      expect(get(id).statusCode, 404);
    });

    test('refuses too large pictures, metadata and other files', () async {
      final a = peer();
      await a.send(const JoinRequest(name: 'Ada'));
      for (final bytes in [
        jpeg(side: 300),
        jpeg(exif: true),
        Uint8List.fromList([...jpeg(), ...List.filled(41 * 1024, 0)]),
        Uint8List.fromList(img.encodePng(img.Image(width: 8, height: 8))),
        Uint8List.fromList([1, 2, 3]),
      ]) {
        await a.picture(bytes);
        expect(ada().avatarId, isNull);
      }
      // Nobody without a seat can leave a picture.
      final stranger = peer();
      await stranger.picture(jpeg());
      final tv = peer();
      await tv.send(const WatchRequest());
      await tv.picture(jpeg());
      expect(ada().avatarId, isNull);
    });

    test('the host takes it away for the lobby or switches it off', () async {
      final a = peer();
      await a.send(const JoinRequest(name: 'Ada'));
      await a.picture(jpeg());
      engine.add(const SetAvatarPolicyEvent(allowed: false));
      await pumpEventQueue();
      expect(ada().avatarId, isNull);
      await a.picture(jpeg(shade: 1));
      expect(ada().avatarId, isNull);
      engine.add(const SetAvatarPolicyEvent(allowed: true));
      await pumpEventQueue();
      await a.picture(jpeg());
      expect(ada().avatarId, isNotNull);
      engine.add(RemovePlayerAvatarEvent(ada().id));
      await pumpEventQueue();
      expect(ada().avatarId, isNull);
      await a.picture(jpeg(shade: 2));
      expect(ada().avatarId, isNull);
      final next = PlayerAvatars()..adopt(engine.avatars);
      expect(next.store(ada().id, jpeg()), isNull);
    });

    test('a waiting request shows it, the next quiz keeps it', () async {
      engine.access.configure(requireApproval: true);
      final a = peer();
      await a.send(const JoinRequest(name: 'Ada'));
      expect(
        a.messages.whereType<AdmissionPendingMessage>().single.avatars,
        isTrue,
      );
      await a.picture(jpeg());
      final id = engine.access.waitingIds.single;
      expect(engine.access.state.requests[id]!.avatar, isNotNull);
      engine.access.decide(id, approve: true);
      await pumpEventQueue();
      await a.picture(jpeg());
      final avatar = ada().avatarId!;

      final next = QuizEngineBloc(
        lobby: LobbyCarry.after(
          engine.state.game,
          quizName: 'x',
          resumeTokenHashes: engine.resumeTokenHashes,
        ),
      );
      final old = engine;
      await hub.replaceEngine(next);
      engine = next;
      await old.close();
      expect(ada().avatarId, avatar);
      expect(next.avatars.bytesOf(avatar), isNotNull);
    });
  });

  test('a real device sends it and sends it again after a reconnect', () async {
    final engine = QuizEngineBloc();
    final server = EmbeddedServer(engine: engine);
    final endpoint = await server.start(port: 0);
    final client = QuizClient(
      baseUri: Uri.parse('http://127.0.0.1:${endpoint.port}'),
    );
    addTearDown(() async {
      await client.dispose();
      await server.stop();
      await engine.close();
    });
    Uint8List? mine = jpeg();
    client.avatar = () => mine;
    Future<void> until(bool Function(Player) test) async {
      for (var i = 0; i < 100; i++) {
        final players = engine.state.game.players.values;
        if (players.isNotEmpty && test(players.single)) return;
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
      fail('never happened');
    }

    await client.connect(name: 'Ada');
    await until((p) => p.avatarId != null);
    final player = engine.state.game.players.values.single;
    // As after a restart of the host: the picture is gone there.
    engine.avatars.clear();
    engine.add(PlayerAvatarChangedEvent(playerId: player.id));
    await until((p) => p.avatarId == null);
    final token = client.resumeToken;
    await client.connect(
      name: 'Ada',
      resumePlayerId: player.id,
      resumeToken: token,
    );
    await until((p) => p.avatarId == player.avatarId);
    mine = null;
    client.offerAvatar();
    await until((p) => p.avatarId == null);
  });
}
