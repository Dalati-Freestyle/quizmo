/// Single meme pictures from the LAN host for a TV on another device (#192):
/// only what the TV shows, only with a TV's credential, in every party.
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/backend/embedded_server.dart';
import 'package:quizmo/backend/handlers/player_credential.dart';
import 'package:quizmo/backend/meme_picture_route_io.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/meme_lan_store.dart';
import 'package:quizmo/core/net/quiz_client.dart';
import 'package:quizmo/core/net/meme_server_store.dart';
import 'package:shelf/shelf.dart';

MemeImage _meme(int width) => MemeImage(
  asset: MediaAsset.upload(
    Uint8List.fromList(img.encodePng(img.Image(width: width, height: 10))),
    'png',
  ),
  name: 'meme$width',
);

class _Fixed extends Fake implements MemeServerStore {
  _Fixed(this.pictures);

  final Map<String, Uint8List> pictures;
  final asked = <String>[];

  @override
  Future<Uint8List> asset(String assetId) async {
    asked.add(assetId);
    return pictures[assetId]!;
  }
}

void main() {
  late MemeLibrary library;
  late QuizEngineBloc engine;
  late MemePictureRoute route;
  late String tv;

  MemeState meme() => engine.state.game.meme!;

  Future<void> send(QuizEngineEvent event) async {
    engine.add(event);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
  }

  /// Asks and reads the answer to its end, like a real device.
  Future<({int statusCode, List<int> body, Map<String, String> headers})> ask(
    String id, {
    Map<String, String>? headers,
  }) async {
    final response = await route.handle(
      Request(
        'GET',
        Uri.parse('http://192.168.2.2:8080/api/memes/picture/$id'),
        headers: headers ?? {tvCredentialHeader: tv},
      ),
      id,
    );
    return (
      statusCode: response.statusCode,
      body: await response.read().expand((part) => part).toList(),
      headers: response.headers,
    );
  }

  setUp(() async {
    final (empty, set) = const MemeLibrary().createSet('Set');
    library = empty.addToSet(set.id, [for (var i = 10; i < 16; i++) _meme(i)]);
    engine = QuizEngineBloc(
      meme: memePartyState(
        MemeFormat(
          sets: [library.sets[set.id]!.ref],
          rounds: 2,
          writeSeconds: 0,
          voteSeconds: 0,
        ),
        library,
      ),
    );
    addTearDown(engine.close);
    route = MemePictureRoute(
      engine: () => engine,
      library: () async => library,
    );
    tv = engine.access.issueReadCredential('tv-1', spectator: true);
    for (final id in ['p1', 'p2', 'p3']) {
      await send(PlayerJoinedEvent(Player(id: id, name: id)));
      await send(ReportMemeSetsEvent(playerId: id, available: meme().sets));
    }
    await send(const StartMemeRoundEvent());
  });

  test('a TV gets the meme on stage, and nothing before', () async {
    expect(meme().phase, MemePhase.writing);
    final templates = meme().assignments;
    for (final id in meme().templates.keys) {
      expect((await ask(id)).statusCode, 404, reason: 'while captioning');
    }
    for (final MapEntry(key: player, value: id) in templates.entries) {
      await send(
        SubmitMemeEvent(
          playerId: player,
          entry: MemeEntry(imageId: id),
        ),
      );
    }
    expect(meme().phase, MemePhase.voting);
    final stage = meme().currentEntry!.imageId;
    final next = meme().entries[meme().votingOrder[1]]!.imageId;
    final response = await ask(stage);
    expect(response.statusCode, 200);
    expect(response.headers['content-type'], 'image/png');
    expect(response.body, library.images[stage]!.asset.bytes);
    expect((await ask(next)).statusCode, 404, reason: 'not on stage yet');

    // Every result stays loadable, also in the next round.
    for (var i = 0; i < 3; i++) {
      await send(const NextMemeEvent());
    }
    expect(meme().phase, MemePhase.roundResult);
    for (final id in templates.values) {
      expect((await ask(id)).statusCode, 200);
    }
    await send(const StartMemeRoundEvent());
    expect((await ask(stage)).statusCode, 200);
  });

  test('a set of the own server that is not in the library', () async {
    final fixed = _Fixed({
      for (final image in library.images.values) image.id: image.asset.bytes!,
    });
    MemeServerStore? store;
    route = MemePictureRoute(
      engine: () => engine,
      library: () async => const MemeLibrary(),
      fixedSets: () async => store,
    );
    for (final MapEntry(key: player, value: id) in meme().assignments.entries) {
      await send(
        SubmitMemeEvent(
          playerId: player,
          entry: MemeEntry(imageId: id),
        ),
      );
    }
    final stage = meme().currentEntry!.imageId;
    expect((await ask(stage)).statusCode, 404);
    store = fixed;
    final answer = await ask(stage);
    expect(answer.statusCode, 200);
    expect(answer.body, library.images[stage]!.asset.bytes);
    final next = meme().entries[meme().votingOrder[1]]!.imageId;
    expect((await ask(next)).statusCode, 404);
    expect(fixed.asked, [stage]);
  });

  test("a player's credential does not open the TV's way", () async {
    for (final MapEntry(key: player, value: id) in meme().assignments.entries) {
      await send(
        SubmitMemeEvent(
          playerId: player,
          entry: MemeEntry(imageId: id),
        ),
      );
    }
    final stage = meme().currentEntry!.imageId;
    final player = engine.access.issueReadCredential('p1-connection');
    for (final headers in [
      const <String, String>{},
      {tvCredentialHeader: player},
      {tvCredentialHeader: 'x' * 500},
      {playerCredentialHeader: playerCredential('p1', tv)},
    ]) {
      expect((await ask(stage, headers: headers)).statusCode, 404);
    }
    // The TV left: its credential is gone.
    engine.access.revokeReadCredential('tv-1');
    expect((await ask(stage)).statusCode, 404);
  });

  test('the next quiz of the lobby knows the TV', () {
    final next = QuizEngineBloc();
    addTearDown(next.close);
    next.access.adoptReadCredentials(engine.access);
    expect(next.access.spectatorOf(tv), 'tv-1');
    expect(next.access.spectatorOf(null), isNull);
  });

  test('a watching TV loads the meme from the running host', () async {
    final server = EmbeddedServer(
      engine: engine,
      memeLibrary: () async => library,
    );
    addTearDown(server.dispose);
    final endpoint = await server.start(port: 0);
    final host = Uri.parse('http://127.0.0.1:${endpoint.port}');
    final client = QuizClient(baseUri: host);
    addTearDown(client.dispose);
    await client.watch();
    final store = LanMemeStore(
      host,
      credential: () => client.tvMemeCredential,
      credentialHeader: tvCredentialHeader,
    );
    addTearDown(store.close);
    for (final MapEntry(key: player, value: id) in meme().assignments.entries) {
      await send(
        SubmitMemeEvent(
          playerId: player,
          entry: MemeEntry(imageId: id),
        ),
      );
    }
    final stage = meme().currentEntry!.imageId;
    expect(await store.asset(stage), library.images[stage]!.asset.bytes);

    // A player is not told that there are any.
    final player = QuizClient(baseUri: host);
    addTearDown(player.dispose);
    await player.connect(name: 'Dora', handshakeProbes: 1);
    expect(player.tvMemeCredential, isNull);
  });
}
