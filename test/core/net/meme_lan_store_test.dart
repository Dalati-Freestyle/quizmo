/// Meme pictures from the LAN host on the device (experimental, #211): order
/// memory → disk → host, the id check, the credential, waiting when the host
/// says "too many" and the parallel limit.
library;

import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quizmo/core/net/meme_lan_store.dart';
import 'package:quizmo/core/net/meme_server_store.dart';

Uint8List _bytes(int seed, [int length = 1000]) => Uint8List.fromList([
  for (var i = 0; i < length; i++) (seed * 31 + i) & 255,
]);

String _id(Uint8List bytes) => sha256.convert(bytes).toString();

final class _Disk implements MemePictureDisk {
  final stored = <String, Uint8List>{};
  @override
  Future<void> open(String party) async {}
  @override
  Future<Uint8List?> read(String id) async => stored[id];
  @override
  Future<void> write(String id, Uint8List bytes) async => stored[id] = bytes;
  @override
  Future<void> clear() async => stored.clear();
}

void main() {
  final host = Uri.parse('http://192.168.2.188:8080/?session=x');
  final pictures = {for (var i = 0; i < 6; i++) _id(_bytes(i)): _bytes(i)};
  final ids = pictures.keys.toList();

  test('loads from the host with the credential, then from memory', () async {
    final seen = <String?>[];
    final store = LanMemeStore(
      host,
      credential: () => 'p1:token',
      client: MockClient((request) async {
        seen.add(request.headers['x-quizmo-player']);
        expect(request.url.path, '/api/memes/picture/${ids.first}');
        expect(request.url.query, isEmpty);
        return http.Response.bytes(pictures[ids.first]!, 200);
      }),
    );
    expect(await store.asset(ids.first), pictures[ids.first]);
    expect(await store.asset(ids.first), pictures[ids.first]);
    expect(seen, ['p1:token']);
    expect(store.stats.fromHost, 1);
    expect(store.stats.fromMemory, 1);
    await store.close();
  });

  test('a damaged picture is refused, a wrong one never stored', () async {
    final disk = _Disk();
    final store = LanMemeStore(
      host,
      credential: () => 'p1:token',
      disk: disk,
      client: MockClient((_) async => http.Response.bytes(_bytes(99), 200)),
    );
    await expectLater(
      store.asset(ids.first),
      throwsA(isA<MemeServerException>()),
    );
    expect(disk.stored, isEmpty);
    await store.close();
  });

  test(
    'the disk cache answers after a reload; the party end empties it',
    () async {
      final disk = _Disk();
      var requests = 0;
      MockClient client() => MockClient((request) async {
        requests++;
        return http.Response.bytes(
          pictures[request.url.pathSegments.last]!,
          200,
        );
      });
      final first = LanMemeStore(
        host,
        credential: () => 'p',
        disk: disk,
        client: client(),
      );
      await first.asset(ids[1]);
      await pumpEventQueue();
      await first.close();
      expect(disk.stored.keys, [ids[1]]);
      final reloaded = LanMemeStore(
        host,
        credential: () => 'p',
        disk: disk,
        client: client(),
      );
      expect(await reloaded.asset(ids[1]), pictures[ids[1]]);
      expect(reloaded.stats.fromDisk, 1);
      expect(requests, 1);
      await reloaded.close(clearDisk: true);
      expect(disk.stored, isEmpty);
    },
  );

  test(
    '"too many" waits and tries again; never more than three at once',
    () async {
      var running = 0;
      var most = 0;
      var refusals = 0;
      final store = LanMemeStore(
        host,
        credential: () => 'p',
        client: MockClient((request) async {
          if (refusals < 2) {
            refusals++;
            return http.Response('', 429);
          }
          running++;
          most = running > most ? running : most;
          await Future<void>.delayed(const Duration(milliseconds: 20));
          running--;
          return http.Response.bytes(
            pictures[request.url.pathSegments.last]!,
            200,
          );
        }),
      );
      final all = await Future.wait([for (final id in ids) store.asset(id)]);
      expect(all, [for (final id in ids) pictures[id]]);
      expect(most, lessThanOrEqualTo(3));
      expect(store.stats.throttled, 2);
      await store.close();
    },
  );

  test('the memory keeps at most its limit, the newest always', () async {
    final store = LanMemeStore(
      host,
      credential: () => 'p',
      maxCacheBytes: 2500,
      client: MockClient(
        (request) async =>
            http.Response.bytes(pictures[request.url.pathSegments.last]!, 200),
      ),
    );
    for (final id in ids) {
      await store.asset(id);
    }
    expect(store.cachedAsset(ids.first), isNull);
    expect(store.cachedAsset(ids.last), isNotNull);
    await store.close();
  });

  test('prefetch loads in order and survives failures', () async {
    final order = <String>[];
    final store = LanMemeStore(
      host,
      credential: () => 'p',
      parallel: 1,
      client: MockClient((request) async {
        final id = request.url.pathSegments.last;
        order.add(id);
        return id == ids[1]
            ? http.Response('', 404)
            : http.Response.bytes(pictures[id]!, 200);
      }),
    );
    await store.prefetch(ids.take(3));
    expect(order, ids.take(3).toList());
    expect(store.cachedAsset(ids[2]), isNotNull);
    expect(store.stats.failures, 1);
    await store.close();
  });
}
