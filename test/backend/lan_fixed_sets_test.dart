@TestOn('vm')
/// A host in the LAN plays a fixed set of its server (#228): nobody else can
/// have it, so the pictures are sent without the experimental switch.
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/lan_discovery.dart';
import 'package:quizmo/core/net/meme_lan_store.dart';
import 'package:quizmo/core/net/meme_server_store.dart';
import 'package:quizmo/core/net/quiz_client.dart';
import 'package:quizmo/presentation/quizmaster/host_server_cubit.dart';

import '../helpers/fake_lan_discovery.dart';

class _Fixed extends Fake implements MemeServerStore {
  _Fixed(this.pictures);
  final Map<String, Uint8List> pictures;
  @override
  Future<Uint8List> asset(String assetId) async => pictures[assetId]!;
}

void main() {
  test('a guest without the set plays along', () async {
    final images = [
      for (var i = 10; i < 18; i++)
        MemeImage(
          asset: MediaAsset.upload(
            Uint8List.fromList(img.encodePng(img.Image(width: i, height: 9))),
            'png',
          ),
        ),
    ];
    final bytes = {for (final image in images) image.id: image.asset.bytes!};
    const ref = MemeSetRef(id: 'big', versionId: 'v', name: 'Kiste');
    final engine = QuizEngineBloc(
      meme: memePartyState(
        const MemeFormat(sets: [ref], rounds: 1, writeSeconds: 0),
        const MemeLibrary(),
        serverSets: {
          'big': MemeServerSet(
            id: 'big',
            versionId: 'v',
            name: 'Kiste',
            images: [for (final image in images) image.withoutData()],
          ),
        },
      ),
    );
    final host = HostServerCubit(
      engine: engine,
      discovery: LanDiscoveryCubit(backend: FakeBackend()),
      memeLibrary: () async => const MemeLibrary(),
      memeStreaming: () async => false,
      fixedMemeSets: () async => _Fixed(bytes),
    );
    addTearDown(() async {
      await host.close();
      await engine.close();
    });
    await host.start(port: 0);
    final port = host.state.endpoint!.port;
    final base = Uri.parse('http://127.0.0.1:$port');
    MemeState meme() => engine.state.game.meme!;
    expect(meme().streamed, isTrue);

    final guest = QuizClient(baseUri: base);
    addTearDown(guest.dispose);
    await guest.connect(name: 'Anna', handshakeProbes: 1);
    engine
      ..add(ReportMemeSetsEvent(playerId: guest.playerId!, available: const []))
      ..add(const StartMemeRoundEvent());
    for (var i = 0; i < 100 && meme().assignments.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final own = meme().assignments[guest.playerId]!;
    final store = LanMemeStore(
      base,
      credential: () => '${guest.playerId}:${guest.resumeToken}',
    );
    addTearDown(store.close);
    expect(await store.asset(own), bytes[own]);
  });
}
