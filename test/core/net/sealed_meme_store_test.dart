/// The fixed sets of a server as an installed app sees them (#228): written by
/// the import tool, served by the real server, opened with the key only.
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/backend/fixed_blocks.dart';
import 'package:quizmo/backend/internet_server.dart';
import 'package:quizmo/backend/web_client_bundle.dart';
import 'package:quizmo/core/crypto/library_key.dart';
import 'package:quizmo/core/data/meme_archive.dart';
import 'package:quizmo/core/data/meme_store_writer_io.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/meme_server_store.dart';
import 'package:quizmo/core/net/relay_access.dart';
import 'package:quizmo/core/net/sealed_meme_store.dart';

MemeImage _meme(int width) => MemeImage(
  asset: MediaAsset.upload(
    Uint8List.fromList(img.encodePng(img.Image(width: width, height: 10))),
    'png',
  ),
  name: 'meme$width',
);

void main() {
  late Directory temp;
  late Directory blocks;
  late InternetServer server;
  late Uri base;
  late MemeLibrary library;
  final key = LibraryKey.random();
  var now = DateTime.utc(2026, 12, 29);

  Future<void> fill() async {
    final zip = File('${temp.path}/a.quizmo-memes.zip')
      ..writeAsBytesSync(
        encodeMemeArchive(library, library.sets.values.toList()),
      );
    await importMemeStore(zip.path, blocks.path, key: key, now: () => now);
  }

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('quizmo-sealed-store');
    blocks = Directory('${temp.path}/memes');
    final (empty, set) = const MemeLibrary().createSet('Kiste');
    library = empty.addToSet(set.id, [for (var i = 10; i < 14; i++) _meme(i)]);
    await fill();
    server = InternetServer(
      publicOrigin: Uri.parse('https://quiz.example.com'),
      fixedBlocks: FixedBlocks(blocks),
      webClient: InMemoryWebClientBundle({
        'index.html': Uint8List.fromList(utf8.encode('<html>quizmo</html>')),
      }),
    );
    base = Uri.parse('http://127.0.0.1:${await server.start(port: 0)}');
  });
  tearDown(() async {
    await server.close();
    await temp.delete(recursive: true);
  });

  SealedMemeStore open({
    LibraryKey? with_,
    int newest = 0,
    void Function(int)? onNewer,
    http.Client? client,
    int maxCacheBytes = 1 << 20,
  }) {
    final store = SealedMemeStore(
      access: RelayAccess(origin: base),
      key: with_ ?? key,
      newest: newest,
      onNewer: onNewer,
      client: client,
      maxCacheBytes: maxCacheBytes,
    );
    addTearDown(store.close);
    return store;
  }

  Matcher fails(String message) => throwsA(
    isA<MemeServerException>().having((e) => e.message, 'message', message),
  );

  test('catalog, set and pictures', () async {
    int? noted;
    final store = open(onNewer: (number) => noted = number);
    final set = library.sets.values.single;
    final info = (await store.catalog()).single;
    expect(info.ref, set.ref);
    expect(info.count, 4);
    expect(noted, store.newest);
    expect(noted, greaterThan(0));

    final loaded = await store.loadSet(set.id);
    expect(loaded.images.map((image) => image.id), set.imageIds);
    expect(loaded.images.every((image) => image.asset.data == null), isTrue);
    final id = set.imageIds.first;
    expect(store.cachedAsset(id), isNull);
    expect(await store.asset(id), library.images[id]!.asset.bytes);
    expect(store.cachedAsset(id), isNotNull);

    await expectLater(
      store.loadSet('other'),
      fails('Der Server hat dieses Set nicht.'),
    );
  });

  test('a picture goes over the line once, the memory stays bounded', () async {
    final asked = <String>[];
    final real = http.Client();
    addTearDown(real.close);
    final ids = library.sets.values.single.imageIds;
    final size = library.images[ids[0]]!.asset.bytes!.length;
    final store = open(
      maxCacheBytes: size * 2 + 20,
      client: MockClient((request) {
        asked.add(request.url.path);
        return real.get(request.url);
      }),
    );
    await Future.wait([store.asset(ids[0]), store.asset(ids[0])]);
    await store.asset(ids[0]);
    expect(asked, hasLength(1));
    expect(asked.single, isNot(contains(ids[0])));
    await store.asset(ids[1]);
    await store.asset(ids[2]);
    expect(store.cachedBytes, lessThanOrEqualTo(size * 2 + 20));
    expect(store.cachedAsset(ids[0]), isNull);
    expect(store.cachedAsset(ids[2]), isNotNull);
  });

  test('another key finds nothing', () async {
    await expectLater(
      open(with_: LibraryKey.random()).catalog(),
      fails('Auf dem Server liegt nichts zu diesem Schlüssel.'),
    );
  });

  test('an older list than before is refused', () async {
    final old = {
      for (final file in blocks.listSync().whereType<File>())
        file.path: file.readAsBytesSync(),
    };
    now = now.add(const Duration(days: 1));
    await fill();
    final store = open();
    await store.catalog();
    old.forEach((path, bytes) => File(path).writeAsBytesSync(bytes));
    await expectLater(
      store.catalog(),
      fails('Der Server liefert eine ältere Liste der Sets als früher.'),
    );
    await expectLater(
      open(newest: store.newest).catalog(),
      throwsA(isA<MemeServerException>()),
    );
  });

  test('changed or swapped blocks are never shown', () async {
    final store = open();
    final ids = library.sets.values.single.imageIds;
    Future<File> file(String id) async =>
        File('${blocks.path}/${(await key.grantFor(id, '')).blockId}');
    final (a, b) = (await file(ids[0]), await file(ids[1]));
    a.writeAsBytesSync(b.readAsBytesSync());
    await expectLater(
      store.asset(ids[0]),
      fails('Unerwartete Antwort des Servers.'),
    );
    final catalog = File('${blocks.path}/${await key.catalogBlock()}');
    catalog.writeAsBytesSync(catalog.readAsBytesSync()..last ^= 1);
    await expectLater(
      store.catalog(),
      fails('Unerwartete Antwort des Servers.'),
    );
  });

  test('a sign-in page is no set', () async {
    await expectLater(
      open(client: MockClient((_) async => http.Response('', 302))).catalog(),
      fails('Der Server verlangt eine Anmeldung.'),
    );
    await expectLater(
      open(client: MockClient((_) => throw const SocketException('x')))
          .catalog(),
      fails('Der Server ist nicht erreichbar.'),
    );
  });

  test('grants only for the server the sets are on', () async {
    final store = open();
    final asset = library.images.values.first.asset;
    final grant = (await store.grantOf(asset, base))!;
    expect(grant.assetId, asset.id);
    expect(grant.mimeType, 'image/png');
    expect(File('${blocks.path}/${grant.blockId}').existsSync(), isTrue);
    expect(
      await store.grantOf(asset, Uri.parse('https://other.example.com')),
      isNull,
    );
  });

  group('the server', () {
    test('serves single blocks with the headers of a block', () async {
      final id = await key.catalogBlock();
      final response = await http.get(base.replace(path: '/blocks/$id'));
      expect(response.statusCode, 200);
      expect(response.headers['content-type'], 'application/octet-stream');
      expect(response.headers['x-content-type-options'], 'nosniff');
      final head = await http.head(base.replace(path: '/blocks/$id'));
      expect(head.statusCode, 200);
      expect(head.bodyBytes, isEmpty);
      final post = await http.post(base.replace(path: '/blocks/$id'));
      expect(post.statusCode, 405);
    });

    test('nothing leads out of the folder, nothing lists it', () async {
      File('${temp.path}/secret').writeAsStringSync('secret');
      for (final path in [
        '/blocks',
        '/blocks/',
        '/blocks/..%2Fsecret',
        '/blocks/${'A' * 43}',
        '/blocks/${'A' * 43}/x',
      ]) {
        final response = await http.get(Uri.parse('$base$path'));
        expect(response.body, isNot(contains('secret')), reason: path);
        expect(response.statusCode, isNot(200), reason: path);
      }
    });

    test('the old readable routes are gone', () async {
      File('${blocks.path}/catalog.json').writeAsStringSync('{"sets":[]}');
      Directory('${blocks.path}/i').createSync();
      final id = library.images.keys.first;
      File('${blocks.path}/i/$id').writeAsStringSync('picture');
      for (final path in ['catalog', 'sets/x', 'i/$id', 'catalog.json', '']) {
        final response = await http.get(Uri.parse('$base/memes/$path'));
        expect(response.statusCode, 404, reason: path);
      }
      expect(FixedBlocks(blocks).hasReadableSets, isTrue);
    });
  });
}
