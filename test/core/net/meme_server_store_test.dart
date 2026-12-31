/// Which sets a host plays from its server (#116, #228).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/meme_server_store.dart';

String _id(String seed) => seed.padRight(64, '0');

void main() {
  group('which sets play from the server', () {
    final local = MemeImage(
      asset: MediaAsset(id: _id('1'), mimeType: 'image/png'),
      name: 'local',
      boxes: const [MemeTextBox(left: 0, top: 0, right: 1, bottom: 0.5)],
    );
    final library = MemeLibrary(
      images: {local.id: local},
      sets: {
        'mine': MemeSet(
          id: 'mine',
          versionId: 'm1',
          name: 'Meine',
          imageIds: [local.id],
        ),
      },
    );
    const mine = MemeSetRef(id: 'mine', versionId: 'm1', name: 'Meine');
    const big = MemeSetRef(id: 'big', versionId: 'old', name: 'Kiste');
    MemeServerSet server(String id, String version, List<MemeImage> images) =>
        MemeServerSet(
          id: id,
          versionId: version,
          name: 'S $id',
          images: images,
        );
    MemeImage remote(String seed) => MemeImage(
      asset: MediaAsset(id: _id(seed), mimeType: 'image/jpeg'),
    );

    test('the rule', () {
      // Not on the server.
      expect(memeSetPlaysFromServer(mine, library, null), isFalse);
      // The same version on both: nobody needs to hold it.
      expect(memeSetPlaysFromServer(mine, library, 'm1'), isTrue);
      // This device plays its own version, the server has another one.
      expect(memeSetPlaysFromServer(mine, library, 'm2'), isFalse);
      // Not here at all: the server's current version is played.
      expect(memeSetPlaysFromServer(big, library, 'new'), isTrue);
    });

    test('a mixed party takes templates from both', () {
      final state = memePartyState(
        const MemeFormat(sets: [mine, big]),
        library,
        serverSets: {
          'big': server('big', 'new', [remote('a'), remote('b')]),
        },
      );
      expect(state.serverSetIds, {'big'});
      expect(state.usesServerSets, isTrue);
      expect(state.localSets, [mine]);
      // The quiz follows the version (and name) the server has now.
      expect(
        state.sets.last,
        const MemeSetRef(id: 'big', versionId: 'new', name: 'S big'),
      );
      expect(state.templates.keys, {local.id, _id('a'), _id('b')});
      expect(state.templates.values.every((t) => t.asset.data == null), isTrue);
    });

    test('without loaded server sets everything is as before', () {
      final state = memePartyState(
        const MemeFormat(sets: [mine, big]),
        library,
      );
      expect(state.serverSetIds, isEmpty);
      expect(state.sets, [mine, big]);
      expect(state.templates.keys, [local.id]);
    });

    test('a template this device also holds keeps its own boxes', () {
      final state = memePartyState(
        const MemeFormat(sets: [big]),
        library,
        serverSets: {
          'big': server('big', 'new', [
            MemeImage(
              asset: MediaAsset(id: local.id, mimeType: 'image/png'),
            ),
          ]),
        },
      );
      expect(state.templates[local.id]!.boxes, local.boxes);
    });
  });
}
