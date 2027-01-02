@TestOn('vm')
/// Sets that are kept in step with the own server: loading, sending, the
/// questions, and which state a party plays.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:quizmo/core/crypto/library_key.dart';
import 'package:quizmo/core/data/background.dart';
import 'package:quizmo/core/data/meme_library_repository.dart';
import 'package:quizmo/core/data/meme_set_sync.dart';
import 'package:quizmo/core/data/quiz_repository.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/meme_library_writer.dart';
import 'package:quizmo/core/net/meme_server_store.dart';
import 'package:quizmo/core/net/relay_access.dart';
import 'package:quizmo/core/net/sealed_meme_store.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:quizmo/presentation/memes/meme_host.dart';
import 'package:quizmo/presentation/memes/meme_library_access.dart';
import 'package:quizmo/presentation/memes/meme_server_access.dart';
import 'package:quizmo/presentation/memes/meme_set_sync.dart';

const _token = 'abcdefghijklmnopqrstuvwxyz-0123456789';
const _box = MemeTextBox(left: 0.1, top: 0.1, right: 0.5, bottom: 0.3);

/// The interface of `lib/backend/library_store.dart` in memory.
class _Server {
  final blocks = <String, Uint8List>{};
  bool down = false;
  late final client = MockClient(answer);

  String _tag(String id) => '"${sha256.convert(blocks[id]!)}"';

  Future<http.Response> answer(http.Request request) async {
    if (down) throw http.ClientException('down');
    final [place, id] = request.url.pathSegments;
    if (place == 'blocks') {
      return blocks[id] == null
          ? http.Response('', 404)
          : http.Response.bytes(blocks[id]!, 200);
    }
    if (request.headers['authorization'] != 'Bearer $_token') {
      return http.Response('', 401);
    }
    if (id.isEmpty) {
      return http.Response(
        jsonEncode({
          'used': 3 << 29,
          'limit': 10 << 30,
          'blocks': [
            for (final entry in blocks.entries)
              {'id': entry.key, 'bytes': entry.value.length},
          ],
        }),
        200,
      );
    }
    final there = blocks.containsKey(id);
    switch (request.method) {
      case 'PUT':
        if (request.headers['if-match'] case final tag?) {
          if (!there || tag != _tag(id)) return http.Response('', 412);
        } else if (there) {
          return http.Response('', 412);
        }
        blocks[id] = request.bodyBytes;
        return http.Response('', there ? 204 : 201);
      case 'DELETE':
        blocks.remove(id);
        return http.Response('', 204);
      default:
        return there
            ? http.Response.bytes(blocks[id]!, 200, headers: {'etag': _tag(id)})
            : http.Response('', 404);
    }
  }
}

final class _Store implements QuizLibraryStore {
  String? contents;
  @override
  Future<String?> read() async => contents;
  @override
  Future<void> write(String value) async => contents = value;
}

Quiz _quiz(MemeFormat format) => Quiz(
  id: 'q',
  name: 'Abend',
  description: '',
  category: '',
  createdAt: DateTime.utc(2027),
  updatedAt: DateTime.utc(2027),
  format: format,
);

MemeImage _meme(int width, {List<MemeTextBox> boxes = const []}) => MemeImage(
  asset: MediaAsset.upload(
    Uint8List.fromList(img.encodePng(img.Image(width: width, height: 10))),
    'png',
  ),
  name: 'meme$width',
  boxes: boxes,
);

void main() {
  final access = RelayAccess(origin: Uri.parse('https://quiz.example.com'));
  final key = LibraryKey.random();
  final one = _meme(20);
  final two = _meme(21);
  final three = _meme(22);
  late _Server server;
  late _Store store;
  late bool token;
  late bool metered;
  late MemeSetSync sync;

  MemeLibraryWriter writer() => MemeLibraryWriter(
    access: access,
    key: key,
    token: _token,
    client: server.client,
  );
  MemeLibrary library() => MemeLibraryAccess.instance.library.value!;
  MemeSet local() => library().sets['set']!;
  Future<MemeServerSet> remote() async => (await writer().load('set'))!;

  MemeSetSync newSync() => MemeSetSync(
    MemeSyncRepository(store),
    openWriter: () async => token ? writer() : null,
    isMetered: () async => metered,
    // Tests start it themselves.
    delay: const Duration(days: 1),
  );

  Future<void> put(List<MemeImage> images, {String id = 'set'}) =>
      writer().upload(
        MemeSet(
          id: id,
          versionId: 'v-server',
          name: 'Kiste',
          imageIds: [for (final image in images) image.id],
        ),
        images,
      );

  Future<void> keep(List<MemeImage> images, {String id = 'set'}) =>
      MemeLibraryAccess.instance.update(
        (library) => library
            .withImages(images)
            .withSet(
              MemeSet(
                id: id,
                versionId: 'v-local',
                name: 'Kiste',
                imageIds: [for (final image in images) image.id],
              ),
            ),
      );

  Future<void> enable({String from = 'set', bool drop = false}) async {
    await MemeServerAccess.instance.loadCatalog(refresh: true);
    await sync.enable(
      from,
      MemeServerAccess.instance.info('set')!,
      dropOnlyHere: drop,
    );
    await sync.syncNow('set');
  }

  setUp(() {
    runBackgroundWorkInline = true;
    addTearDown(() => runBackgroundWorkInline = false);
    TestWidgetsFlutterBinding.ensureInitialized();
    server = _Server();
    store = _Store();
    token = true;
    metered = false;
    MemeServerAccess.use(
      MemeServerAccess(
        SealedMemeStore(access: access, key: key, client: server.client),
      ),
    );
    addTearDown(() => MemeServerAccess.use(MemeServerAccess(null)));
    MemeLibraryAccess.use(MemeLibraryAccess(MemeLibraryRepository.memory()));
    sync = newSync();
    MemeSetSync.use(sync);
    addTearDown(() => sync.close());
  });

  test(
    'both sides get what they lack and then have the same version',
    () async {
      await put([one, two]);
      await keep([two, three]);
      await enable();
      final there = await remote();
      expect(
        {for (final image in there.images) image.id},
        {one.id, two.id, three.id},
      );
      expect(local().imageIds.toSet(), {one.id, two.id, three.id});
      expect(local().versionId, there.versionId);
      expect(library().images[one.id]!.asset.bytes, one.asset.bytes);
      expect(sync.status.value['set']!.phase, MemeSyncPhase.current);
      // Nothing to do any more: nothing is written.
      final before = {...server.blocks};
      await sync.syncNow('set');
      expect(server.blocks, before);
    },
  );

  test('an old template is dropped instead of uploaded on request', () async {
    await put([one]);
    await keep([one, two]);
    await enable(drop: true);
    expect((await remote()).images, hasLength(1));
    expect(local().imageIds, [one.id]);
  });

  test('a set with another id becomes the one of the server', () async {
    await put([one, two]);
    await keep([one], id: 'phone');
    final quiz = _quiz(MemeFormat(sets: [library().sets['phone']!.ref]));
    await MemeServerAccess.instance.loadCatalog(refresh: true);
    var followed = <Quiz>[];
    await sync.enable(
      'phone',
      MemeServerAccess.instance.info('set')!,
      quizzes: [quiz],
      followQuizzes: (changed) async => followed = changed,
    );
    expect(library().sets.keys, ['set']);
    expect((followed.single.format as MemeFormat).sets.single.id, 'set');
  });

  test('changes travel in both directions, a removal is asked for', () async {
    await put([one, two]);
    await keep([one, two]);
    await enable();

    await MemeLibraryAccess.instance.update(
      (library) => library
          .withImage(library.images[one.id]!.withLayout(const [_box], null))
          .removeFromSet('set', {two.id}),
    );
    await sync.syncNow('set');
    final there = await remote();
    expect(there.images, hasLength(2), reason: 'nobody answered yet');
    expect(there.images.first.boxes, const [_box]);
    expect(sync.removedHere('set', library()), {two.id});

    await sync.deleteForAll('set', {two.id});
    await sync.syncNow('set');
    expect((await remote()).images, hasLength(1));
    expect(sync.removedHere('set', library()), isEmpty);
    expect(local().versionId, (await remote()).versionId);

    await writer().removeTemplates('set', {one.id});
    await sync.syncNow('set');
    expect(local().imageIds, isEmpty);
  });

  test('a removed template can be brought back', () async {
    await put([one, two]);
    await keep([one, two]);
    await enable();
    await MemeLibraryAccess.instance.update(
      (library) => library.removeFromSet('set', {two.id}),
    );
    await sync.bringBack('set', {two.id});
    expect(local().imageIds.toSet(), {one.id, two.id});
  });

  test('without a write token own templates stay and are counted', () async {
    await put([one]);
    await keep([two]);
    token = false;
    await enable();
    expect(local().imageIds.toSet(), {one.id, two.id});
    expect((await remote()).images, hasLength(1));
    expect(sync.status.value['set']!.unsent, 1);
  });

  test('pictures wait for a connection that costs nothing', () async {
    await put([one, two]);
    await keep([one]);
    metered = true;
    await enable();
    expect(sync.status.value['set']!.phase, MemeSyncPhase.waiting);
    expect(sync.status.value['set']!.waiting, 1);
    expect(local().imageIds, [one.id]);
    await sync.syncNow('set', allowData: true);
    expect(local().imageIds.toSet(), {one.id, two.id});
  });

  test('it goes on after a restart; an unreachable server is said', () async {
    await put([one]);
    await keep([one]);
    await enable();
    await put([one, two]);
    sync.close();
    sync = newSync();
    await sync.start();
    expect(sync.isOn('set'), isTrue);
    server.down = true;
    await sync.syncNow('set');
    expect(sync.status.value['set']!.phase, MemeSyncPhase.failed);
    server.down = false;
    await sync.syncNow('set');
    expect(local().imageIds, hasLength(2));
  });

  test('two changes of the library at once both count', () async {
    await keep([one]);
    await Future.wait([
      MemeLibraryAccess.instance.update((l) => l.addToSet('set', [two])),
      MemeLibraryAccess.instance.update((l) => l.addToSet('set', [three])),
    ]);
    expect(local().imageIds, hasLength(3));
  });

  group('hosting', () {
    Future<Quiz?> host(WidgetTester tester, String choice) async {
      await tester.runAsync(() async {
        await put([one, two]);
        await keep([one]);
      });
      Quiz? result;
      final quiz = _quiz(MemeFormat(sets: [local().ref]));
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [AppLocalizations.delegate],
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async =>
                  result = await prepareMemeHosting(context, quiz),
              child: const Text('host'),
            ),
          ),
        ),
      );
      Future<void> settle() async {
        for (var i = 0; i < 12; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      await tester.tap(find.text('host'));
      await settle();
      expect(
        find.textContaining('The server has a different version'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('meme-prepare-host')));
      await settle();
      expect(result, isNull, reason: 'the host is asked first');
      await tester.tap(find.byKey(ValueKey('meme-choice-$choice')));
      await settle();
      sync.close();
      await tester.pumpWidget(const SizedBox());
      return result;
    }

    MemeSetRef played(Quiz? quiz) => (quiz!.format as MemeFormat).sets.single;

    testWidgets('the state of the server, this time only', (tester) async {
      expect(played(await host(tester, 'server')).versionId, 'v-server');
      expect(sync.isOn('set'), isFalse);
    });

    testWidgets('the state of the server, and the device follows', (
      tester,
    ) async {
      expect(played(await host(tester, 'sync')).versionId, 'v-server');
      expect(sync.isOn('set'), isTrue);
    });

    testWidgets('the state of this device', (tester) async {
      expect(played(await host(tester, 'device')).versionId, 'v-local');
      expect(sync.isOn('set'), isFalse);
    });
  });
}
