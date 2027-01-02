/// The app changes the sets of a real server (#260), alone and while somebody
/// else does the same.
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
import 'package:quizmo/backend/library_store.dart';
import 'package:quizmo/backend/web_client_bundle.dart';
import 'package:quizmo/core/crypto/library_key.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/meme_library_writer.dart';
import 'package:quizmo/core/net/meme_server_store.dart';
import 'package:quizmo/core/net/relay_access.dart';
import 'package:quizmo/core/net/sealed_meme_store.dart';

const _token = 'abcdefghijklmnopqrstuvwxyz-0123456789';
const _box = MemeTextBox(left: 0.1, top: 0.1, right: 0.5, bottom: 0.3);
const _other = MemeTextBox(left: 0.4, top: 0.6, right: 0.9, bottom: 0.9);

MemeImage _meme(int width, {List<MemeTextBox> boxes = const []}) => MemeImage(
  asset: MediaAsset.upload(
    Uint8List.fromList(img.encodePng(img.Image(width: width, height: 10))),
    'png',
  ),
  name: 'geheim$width',
  boxes: boxes,
);

void main() {
  late Directory folder;
  late InternetServer server;
  late RelayAccess access;
  late LibraryKey key;
  late MemeSet set;
  final a = _meme(10);
  final b = _meme(11, boxes: const [_box]);
  final c = _meme(12);
  var now = DateTime.now();

  setUp(() async {
    now = DateTime.now();
    key = LibraryKey.random();
    folder = await Directory.systemTemp.createTemp('quizmo-writer');
    server = InternetServer(
      publicOrigin: Uri.parse('https://quiz.example.com'),
      fixedBlocks: FixedBlocks(folder),
      library: LibraryStore(
        folder,
        writers: LibraryWriters.fromSetting('laptop:$_token')!,
        now: () => now,
      ),
      webClient: InMemoryWebClientBundle({'index.html': Uint8List(1)}),
    );
    access = RelayAccess(
      origin: Uri.parse('http://127.0.0.1:${await server.start(port: 0)}'),
      // The token replaces it on the way to the store only.
      signIn: const PasswordSignIn(user: 'u', password: 'p'),
    );
    set = MemeSet(
      id: newMemeUuid(),
      versionId: newMemeUuid(),
      name: 'Geheimkiste',
      imageIds: [a.id, b.id],
    );
  });
  tearDown(() async {
    await server.close();
    await folder.delete(recursive: true);
  });

  MemeLibraryWriter writer({http.Client? client, String token = _token}) {
    final writer = MemeLibraryWriter(
      access: access,
      key: key,
      token: token,
      client: client,
    );
    addTearDown(writer.close);
    return writer;
  }

  /// What a second device sees that only has the key.
  Future<(MemeServerSetInfo, MemeServerSet, SealedMemeStore)> played() async {
    final store = SealedMemeStore(access: access, key: key);
    addTearDown(store.close);
    final info = (await store.catalog()).single;
    return (info, await store.loadSet(info.id), store);
  }

  Matcher fails(String part) => throwsA(
    isA<MemeServerException>().having(
      (e) => e.message,
      'message',
      contains(part),
    ),
  );

  test('an uploaded set is played by another device at once', () async {
    final steps = <(int, int)>[];
    expect(
      await writer().upload(set, [
        a,
        b,
      ], onProgress: (done, total) => steps.add((done, total))),
      isTrue,
    );
    expect(steps.first, (0, 2));
    expect(steps.last, (2, 2));
    final (info, loaded, store) = await played();
    expect(info.ref, set.ref);
    expect(loaded.images.map((image) => image.id), [a.id, b.id]);
    expect(loaded.images.last.boxes, const [_box]);
    expect(await store.asset(a.id), a.asset.bytes);
  });

  test('nothing readable reaches the server', () async {
    final sent = <String>[];
    final real = http.Client();
    addTearDown(real.close);
    final spy = MockClient((request) async {
      sent
        ..add('${request.url} ${request.headers}')
        ..add(latin1.decode(request.bodyBytes));
      return http.Response.fromStream(
        await real.send(
          http.Request(request.method, request.url)
            ..headers.addAll(request.headers)
            ..bodyBytes = request.bodyBytes,
        ),
      );
    });
    await writer(client: spy).upload(set, [a, b]);
    await writer(client: spy).renameSet(set.id, 'Geheimkiste 2');
    final files = [
      for (final file
          in folder.listSync(recursive: true).whereType<File>()) ...[
        file.path,
        latin1.decode(file.readAsBytesSync()),
      ],
    ];
    for (final text in [...sent, ...files]) {
      for (final secret in [
        'Geheim',
        'geheim',
        a.id,
        set.id,
        'PNG',
        key.text.split('|').last,
      ]) {
        expect(text.contains(secret), isFalse, reason: secret);
      }
    }
    expect(files.any((text) => text.contains(_token)), isFalse);
  });

  test('a broken upload leaves no set and goes on later', () async {
    final real = http.Client();
    addTearDown(real.close);
    var puts = 0;
    var breaks = true;
    final flaky = MockClient((request) async {
      if (request.method == 'PUT' && ++puts > 2 && breaks) {
        throw http.ClientException('gone');
      }
      return http.Response.fromStream(
        await real.send(
          http.Request(request.method, request.url)
            ..headers.addAll(request.headers)
            ..bodyBytes = request.bodyBytes,
        ),
      );
    });
    final images = [for (var i = 10; i < 18; i++) _meme(i)];
    await expectLater(
      writer(client: flaky).upload(set, images),
      fails('nicht erreichbar'),
    );
    expect(await writer().sets(), isEmpty);
    breaks = false;
    puts = 0;
    expect(await writer(client: flaky).upload(set, images), isTrue);
    // Six pictures that were missing, the set and the list.
    expect(puts, 8);
    expect((await played()).$2.images, hasLength(8));

    expect(await writer().upload(set, [a], cancelled: () => true), isFalse);
  });

  test('a set the server knows loses nothing', () async {
    await writer().upload(set, [a, b]);
    await writer().editTemplate(b.withLayout(const [_other], null));
    // This device had another template and boxes for the first one.
    final next = set.copyWith(
      versionId: newMemeUuid(),
      imageIds: [a.id, b.id, c.id],
    );
    await writer().upload(next, [
      a.withLayout(const [_box], null),
      b,
      c,
    ]);
    final (info, loaded, _) = await played();
    expect(info.versionId, next.versionId);
    expect(loaded.images.map((image) => image.boxes.length), [1, 1, 0]);
    expect(loaded.images[1].boxes, const [_other]);

    // The older set again: the third template stays.
    await writer().upload(set, [a, b]);
    expect((await played()).$1, info);
  });

  test('simultaneous changes are both kept', () async {
    await writer().upload(set, [a, b]);
    final one = writer();
    final two = writer();
    await Future.wait([
      one.upload(set.copyWith(versionId: newMemeUuid()), [a, b, c]),
      two.editTemplate(a.withLayout(const [_box], null)),
      two.renameSet(set.id, 'Neu'),
    ]);
    final (info, loaded, _) = await played();
    expect(info.name, 'Neu');
    expect(info.count, 3);
    expect(loaded.images.first.boxes, const [_box]);
  });

  test('boxes and crop change every set with the picture', () async {
    final second = MemeSet(
      id: newMemeUuid(),
      versionId: newMemeUuid(),
      name: 'Zweite',
      imageIds: [a.id],
    );
    await writer().upload(set, [a, b]);
    await writer().upload(second, [a]);
    const crop = MemeCrop(left: 0, top: 0, right: 1, bottom: 0.5);
    await writer().editTemplate(
      a.withLayout(const [_box], crop).copyWith(name: 'x'),
    );
    for (final id in [set.id, second.id]) {
      final image = (await writer().load(id))!.images.first;
      expect((image.name, image.crop), ('x', crop));
      expect(image.boxes, const [_box]);
    }
    // They belong to the picture: the quizzes' versions stay.
    expect((await writer().load(set.id))!.versionId, set.versionId);
    await writer().editTemplate(a.withLayout(const [], null));
    expect((await writer().load(set.id))!.images.first.crop, isNull);

    await writer().removeTemplates(set.id, {a.id});
    final left = (await writer().load(set.id))!;
    expect(left.images.single.id, b.id);
    expect(left.versionId, isNot(set.versionId));
    await writer().removeSet(second.id);
    expect((await writer().sets()).single.id, set.id);
    await expectLater(writer().editTemplate(a), fails('nicht mehr'));
  });

  test('fields of a newer app stay', () async {
    await writer().upload(set, [a, b]);
    // As a newer app would have written it.
    final first = writer();
    final entry = (await first.sets()).single;
    final json = {
      ...(jsonDecode(
        utf8.decode(
          await key.open(
            await key.setBlock(entry.hash),
            File('${folder.path}/${await key.setBlock(entry.hash)}')
                .readAsBytesSync(),
          ),
        ),
      ) as Map<String, dynamic>),
    };
    expect(json['images'], hasLength(2));
    await first.renameSet(set.id, 'Anders');
    final after = (await writer().sets()).single;
    final stored = jsonDecode(
      utf8.decode(
        await key.open(
          await key.setBlock(after.hash),
          File('${folder.path}/${await key.setBlock(after.hash)}')
              .readAsBytesSync(),
        ),
      ),
    );
    expect(stored, {...json, 'name': 'Anders'});
  });

  test('the clean up takes only what nobody needs', () async {
    await writer().upload(set, [a, b]);
    await writer().removeTemplates(set.id, {a.id});
    final foreign = LibraryKey.random();
    final theirs = await foreign.catalogBlock();
    File('${folder.path}/$theirs')
        .writeAsBytesSync(await foreign.seal(theirs, Uint8List(3)));
    // The picture and the old content of the set were just in use.
    expect(await writer().cleanUp(), (removed: 0, later: 2));
    now = now.add(const Duration(hours: 25));
    expect(await writer().cleanUp(), (removed: 2, later: 0));
    expect(await writer().cleanUp(), (removed: 0, later: 0));
    expect(File('${folder.path}/$theirs').existsSync(), isTrue);

    // A game that is running still gets its picture, for another day.
    final (_, loaded, store) = await played();
    expect(loaded.images.single.id, b.id);
    expect(await store.asset(a.id), a.asset.bytes);
    now = now.add(const Duration(hours: 25));
    await server.library!.sweep();
    final later = SealedMemeStore(access: access, key: key);
    addTearDown(later.close);
    await expectLater(later.asset(a.id), throwsA(isA<MemeServerException>()));
    expect(await later.asset(b.id), b.asset.bytes);
  });

  test('a damaged list changes nothing and is restored from a copy', () async {
    await writer().upload(set, [a, b]);
    await writer().renameSet(set.id, 'Neu');
    final file = File('${folder.path}/${await key.catalogBlock()}')
      ..writeAsBytesSync([1, 2, 3]);
    await expectLater(writer().renameSet(set.id, 'X'), fails('beschädigt'));
    await expectLater(writer().cleanUp(), fails('beschädigt'));
    expect(file.readAsBytesSync(), [1, 2, 3]);
    // As deploy/README.md says.
    final copies = Directory('${folder.path}/versions').listSync()
      ..sort((x, y) => x.path.compareTo(y.path));
    File(copies.last.path).copySync(file.path);
    expect((await writer().sets()).single.name, 'Geheimkiste');
  });

  test('a wrong token and an older list are refused', () async {
    await expectLater(writer(token: 'x').space(), fails('Schreib-Token'));
    await expectLater(
      writer(token: 'x').upload(set, [a]),
      fails('Schreib-Token'),
    );
    expect(folder.listSync(), isEmpty);
    await writer().upload(set, [a]);
    final space = await writer().space();
    expect(space.used, greaterThan(0));
    final ahead = writer()..newest = 1 << 40;
    await expectLater(ahead.sets(), fails('ältere Liste'));
  });
}
