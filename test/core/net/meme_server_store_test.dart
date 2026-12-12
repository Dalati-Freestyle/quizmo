/// The client of the server's meme store (#116, server-hosted sets):
/// catalog, the templates of a set without bytes, single pictures with a
/// bounded cache, and the rule that decides which sets play from the server.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/meme_server_store.dart';

String _id(String seed) => seed.padRight(64, '0');

JsonMap _image(String seed, {String mimeType = 'image/png'}) => {
  'asset': {'id': _id(seed), 'mimeType': mimeType},
  'name': seed,
  'boxes': [
    {'left': 0.1, 'top': 0.1, 'right': 0.9, 'bottom': 0.3},
  ],
};

void main() {
  final requests = <String>[];
  late Map<String, http.Response Function()> routes;

  HttpMemeServerStore store({
    int maxCacheBytes = 1000,
    Uri? base,
    Future<void>? gate,
  }) => HttpMemeServerStore(
    base ?? Uri.parse('https://quiz.example'),
    maxCacheBytes: maxCacheBytes,
    client: MockClient((request) async {
      requests.add(request.url.toString());
      await gate;
      return routes[request.url.path]?.call() ?? http.Response('nope', 404);
    }),
  );

  setUp(() {
    requests.clear();
    routes = {};
  });

  group('catalog', () {
    test('lists the sets of the server', () async {
      routes['/memes/catalog'] = () => http.Response(
        jsonEncode({
          'version': 1,
          'sets': [
            {
              'id': 'big',
              'versionId': 'v7',
              'name': 'Große Kiste',
              'count': 4200,
            },
          ],
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
      final sets = await store().catalog();
      expect(sets, const [
        MemeServerSetInfo(
          id: 'big',
          versionId: 'v7',
          name: 'Große Kiste',
          count: 4200,
        ),
      ]);
      expect(
        sets.single.ref,
        const MemeSetRef(id: 'big', versionId: 'v7', name: 'Große Kiste'),
      );
      expect(requests, ['https://quiz.example/memes/catalog']);
    });

    test('a server without sets has an empty catalog', () async {
      routes['/memes/catalog'] = () =>
          http.Response('{"version":1,"sets":[]}', 200);
      expect(await store().catalog(), isEmpty);
    });

    test('no store, a web page or a newer catalog are failures', () async {
      await expectLater(
        store().catalog(),
        throwsA(
          isA<MemeServerException>().having((e) => e.statusCode, 'status', 404),
        ),
      );
      routes['/memes/catalog'] = () =>
          http.Response('<!doctype html><html></html>', 200);
      await expectLater(store().catalog(), throwsA(isA<MemeServerException>()));
      routes['/memes/catalog'] = () =>
          http.Response('{"version":2,"sets":[]}', 200);
      await expectLater(store().catalog(), throwsA(isA<MemeServerException>()));
      routes['/memes/catalog'] = () =>
          http.Response('{"version":1,"sets":[{"id":"x"}]}', 200);
      await expectLater(store().catalog(), throwsA(isA<MemeServerException>()));
    });

    test('a path prefix of the base is kept', () async {
      routes['/quizmo/memes/catalog'] = () =>
          http.Response('{"version":1,"sets":[]}', 200);
      await store(base: Uri.parse('https://quiz.example/quizmo/')).catalog();
      expect(requests, ['https://quiz.example/quizmo/memes/catalog']);
    });
  });

  group('a set', () {
    test('comes as templates without bytes', () async {
      routes['/memes/sets/big'] = () => http.Response.bytes(
        utf8.encode(
          jsonEncode({
            'id': 'big',
            'versionId': 'v7',
            'name': 'Große Kiste',
            'images': [
              _image('a'),
              {
                ..._image('b', mimeType: 'video/mp4'),
                'poster': {'id': _id('c'), 'mimeType': 'image/jpeg'},
              },
              // Not readable by this app: left out, the set still loads.
              {
                'asset': {'id': 'short', 'mimeType': 'image/png'},
              },
              // Twice in the answer: once in the set.
              _image('a'),
            ],
          }),
        ),
        200,
      );
      final set = await store().loadSet('big');
      expect(set.ref.versionId, 'v7');
      expect(set.name, 'Große Kiste');
      expect(set.images.map((image) => image.id), [_id('a'), _id('b')]);
      expect(set.images.every((image) => image.asset.data == null), isTrue);
      expect(set.images.first.boxes, hasLength(1));
      expect(set.images.last.isVideo, isTrue);
      expect(set.images.last.poster!.id, _id('c'));
      expect(set.images.last.poster!.data, isNull);
    });

    test('an unknown set and a wrong answer fail', () async {
      await expectLater(
        store().loadSet('gone'),
        throwsA(
          isA<MemeServerException>().having((e) => e.statusCode, 'status', 404),
        ),
      );
      routes['/memes/sets/big'] = () => http.Response(
        jsonEncode({
          'id': 'other',
          'versionId': 'v',
          'name': 'n',
          'images': <Object>[],
        }),
        200,
      );
      await expectLater(
        store().loadSet('big'),
        throwsA(isA<MemeServerException>()),
      );
      routes['/memes/sets/big'] = () =>
          http.Response('{"id":"big","versionId":"v","name":"n"}', 200);
      await expectLater(
        store().loadSet('big'),
        throwsA(isA<MemeServerException>()),
      );
    });
  });

  group('a picture', () {
    void serve(String seed, int length) =>
        routes['/memes/i/${_id(seed)}'] = () =>
            http.Response.bytes(Uint8List(length), 200);

    test('is requested once and then comes from memory', () async {
      serve('a', 100);
      final memes = store();
      expect(memes.cachedAsset(_id('a')), isNull);
      final bytes = await memes.asset(_id('a'));
      expect(bytes, hasLength(100));
      expect(await memes.asset(_id('a')), same(bytes));
      expect(memes.cachedAsset(_id('a')), same(bytes));
      expect(requests, ['https://quiz.example/memes/i/${_id('a')}']);
    });

    test('requests under way are shared', () async {
      serve('a', 100);
      final gate = Completer<void>();
      final memes = store(gate: gate.future);
      final first = memes.asset(_id('a'));
      final second = memes.asset(_id('a'));
      gate.complete();
      expect(await first, same(await second));
      expect(requests, hasLength(1));
    });

    test('the least recently used pictures leave a full cache', () async {
      for (final seed in ['a', 'b', 'c']) {
        serve(seed, 400);
      }
      final memes = store(maxCacheBytes: 1000);
      await memes.asset(_id('a'));
      await memes.asset(_id('b'));
      // Used again: "b" is now the oldest.
      await memes.asset(_id('a'));
      await memes.asset(_id('c'));
      expect(memes.cachedBytes, 800);
      expect(memes.cachedAsset(_id('b')), isNull);
      expect(memes.cachedAsset(_id('a')), isNotNull);
      expect(memes.cachedAsset(_id('c')), isNotNull);
      await memes.asset(_id('b'));
      expect(requests.where((url) => url.endsWith(_id('b'))), hasLength(2));
    });

    test('a picture larger than the budget is handed out, not kept', () async {
      serve('a', 2000);
      final memes = store(maxCacheBytes: 1000);
      expect(await memes.asset(_id('a')), hasLength(2000));
      expect(memes.cachedBytes, 0);
    });

    test('a failure is not remembered', () async {
      final memes = store();
      await expectLater(
        memes.asset(_id('a')),
        throwsA(isA<MemeServerException>()),
      );
      serve('a', 10);
      expect(await memes.asset(_id('a')), hasLength(10));
      routes['/memes/i/${_id('e')}'] = () => http.Response.bytes(const [], 200);
      await expectLater(
        memes.asset(_id('e')),
        throwsA(isA<MemeServerException>()),
      );
    });

    test('only content ids are asked for', () async {
      await expectLater(
        store().asset('../catalog'),
        throwsA(isA<MemeServerException>()),
      );
      expect(requests, isEmpty);
    });

    test('a broken connection is a store failure', () async {
      final memes = HttpMemeServerStore(
        Uri.parse('https://quiz.example'),
        client: MockClient((_) => throw http.ClientException('offline')),
      );
      await expectLater(memes.catalog(), throwsA(isA<MemeServerException>()));
      await expectLater(
        memes.asset(_id('a')),
        throwsA(isA<MemeServerException>()),
      );
    });
  });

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
