/// The meme sets of a party for players in the LAN (#209): the host writes
/// the archive once into a file, offers it with size and SHA-256 and serves it
/// in ranges; the player's client fetches, checks and imports it.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/backend/handlers/meme_archive_handler.dart';
import 'package:quizmo/backend/handover/handover_platform.dart';
import 'package:quizmo/backend/meme_archive_offer_io.dart';
import 'package:quizmo/core/data/meme_archive.dart';
import 'package:quizmo/core/handover/handover_client.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/meme_archive_client.dart';
import 'package:quizmo/core/net/meme_server_store.dart' show memePartyState;
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

MemeImage _meme(int width) => MemeImage(
  asset: MediaAsset.upload(
    Uint8List.fromList(
      img.encodePng(
        img.Image(width: width, height: width)
          ..clear(img.ColorRgb8(width, 0, 0)),
      ),
    ),
    'png',
  ),
  name: 'meme$width',
  boxes: const [MemeTextBox(left: 0.1, top: 0.1, right: 0.9, bottom: 0.3)],
);

const _credential = 'p1:secret';

void main() {
  late MemeLibrary library;
  late MemeSet set;
  late MemeSet other;
  late GameState game;
  late FileMemeArchiveOffer offer;
  late HttpServer server;
  late Uri host;
  var libraryLoads = 0;

  Future<void> serve(MemeArchiveOffer? offer, {Duration? wait}) async {
    server = await shelf_io.serve(
      (Request request) {
        final path = request.url.path;
        if (path == 'api/memes/archive') {
          return handleMemeArchive(
            request,
            offer,
            file: false,
            joined: request.headers['x-quizmo-player'] == _credential,
            wait: wait ?? memeArchiveInfoWait,
          );
        }
        if (path == 'api/memes/archive/file') {
          return handleMemeArchive(
            request,
            offer,
            file: true,
            joined: request.headers['x-quizmo-player'] == _credential,
          );
        }
        return Response.notFound('');
      },
      InternetAddress.loopbackIPv4,
      0,
    );
    host = Uri.parse('http://127.0.0.1:${server.port}/?session=abc');
  }

  setUp(() {
    final (empty, created) = const MemeLibrary().createSet('Klassiker');
    library = empty.addToSet(created.id, [_meme(20), _meme(30), _meme(40)]);
    final (withSecond, second) = library.createSet('Neu');
    library = withSecond.addToSet(second.id, [_meme(50)]);
    set = library.sets[created.id]!;
    other = library.sets[second.id]!;
    game = GameState(
      meme: memePartyState(MemeFormat(sets: [set.ref, other.ref]), library),
    );
    libraryLoads = 0;
    offer = FileMemeArchiveOffer(
      game: () => game,
      library: () async {
        libraryLoads++;
        return library;
      },
    );
  });

  tearDown(() async {
    await server.close(force: true);
    await offer.dispose();
  });

  test('a player fetches, checks and reads a set of the party', () async {
    await serve(offer);
    final client = MemeArchiveClient(
      host,
      set.id,
      credential: _credential,
      pieceBytes: 100,
    );
    expect(await client.offered(), isTrue);
    // Asking whether a set is offered writes nothing.
    expect(libraryLoads, 0);
    final info = (await client.info())!;
    expect(info.name, 'Klassiker');
    final progress = <int>[];
    final file = await client.fetch(
      info,
      await createHandoverSink(),
      onProgress: progress.add,
    );
    client.close();
    expect(progress.last, info.bytes);
    expect(progress.length, greaterThan(1));
    final bytes = file.bytes ?? await File(file.path!).readAsBytes();
    if (file.path case final path?) await deleteHandoverFile(path);
    final archive = decodeMemeArchive(Uint8List.fromList(bytes));
    expect(archive.sets.single.set.id, set.id);
    expect(archive.sets.single.set.versionId, set.versionId);
    expect(archive.sets.single.images, hasLength(3));
    // Written once for every player.
    final again = MemeArchiveClient(host, set.id, credential: _credential);
    expect((await again.info())!.sha256, info.sha256);
    again.close();
    expect(libraryLoads, 1);
    // Every set has an archive of its own.
    final second = MemeArchiveClient(host, other.id, credential: _credential);
    final secondInfo = (await second.info())!;
    expect(secondInfo.name, 'Neu');
    final secondFile = await second.fetch(
      secondInfo,
      await createHandoverSink(),
    );
    second.close();
    final secondBytes =
        secondFile.bytes ?? await File(secondFile.path!).readAsBytes();
    if (secondFile.path case final path?) await deleteHandoverFile(path);
    final secondArchive = decodeMemeArchive(Uint8List.fromList(secondBytes));
    expect(secondArchive.sets.single.set.id, other.id);
    expect(secondArchive.sets.single.images, hasLength(1));
    expect(libraryLoads, 2);
  });

  test('the host answers 202 while it still writes the archive', () async {
    final slow = Completer<MemeLibrary>();
    offer = FileMemeArchiveOffer(game: () => game, library: () => slow.future);
    await serve(offer, wait: Duration.zero);
    final client = MemeArchiveClient(
      host,
      set.id,
      credential: _credential,
      pollInterval: const Duration(milliseconds: 20),
    );
    expect(await client.offered(), isTrue);
    var preparing = 0;
    final info = client.info(onPreparing: () => preparing++);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    slow.complete(library);
    expect((await info)!.bytes, greaterThan(0));
    expect(preparing, greaterThan(0));
    client.close();
  });

  test(
    'nothing is offered without sets, by an older host or a relay',
    () async {
      await serve(offer);
      final unknown = MemeArchiveClient(
        host,
        'unknown',
        credential: _credential,
      );
      expect(await unknown.offered(), isFalse);
      expect(await unknown.info(), isNull);
      unknown.close();
      game = const GameState();
      final client = MemeArchiveClient(host, set.id, credential: _credential);
      expect(await client.offered(), isFalse);
      expect(await client.info(), isNull);
      client.close();
      await server.close(force: true);
      await serve(null);
      final none = MemeArchiveClient(host, set.id, credential: _credential);
      expect(await none.offered(), isFalse);
      none.close();
    },
  );

  test('a set in another version than the party is not offered', () async {
    game = GameState(
      meme: memePartyState(
        MemeFormat(
          sets: [MemeSetRef(id: set.id, versionId: 'other', name: set.name)],
        ),
        library,
      ),
    );
    await serve(offer);
    final client = MemeArchiveClient(host, set.id, credential: _credential);
    expect(await client.offered(), isTrue);
    expect(await client.info(), isNull);
    client.close();
  });

  test('nobody but a joined player gets anything', () async {
    await serve(offer);
    final stranger = MemeArchiveClient(host, set.id);
    expect(await stranger.offered(), isFalse);
    expect(await stranger.info(), isNull);
    stranger.close();
    final wrong = MemeArchiveClient(host, set.id, credential: 'p1:guess');
    expect(await wrong.offered(), isFalse);
    wrong.close();
    expect(libraryLoads, 0);
  });

  test('ranges are checked and a wrong file is refused', () async {
    await serve(offer);
    final client = MemeArchiveClient(host, set.id, credential: _credential);
    final info = (await client.info())!;
    final file = Uri.parse(
      'http://127.0.0.1:${server.port}/api/memes/archive/file?set=${set.id}',
    );
    final http = HttpClient();
    Future<int> status(String range) async {
      final request = await http.getUrl(file);
      request.headers.set('range', range);
      request.headers.set('x-quizmo-player', _credential);
      final response = await request.close();
      await response.drain<void>();
      return response.statusCode;
    }

    expect(await status('bytes=0-9'), 206);
    expect(await status('bytes=0-${info.bytes}'), 416);
    expect(await status(''), 416);
    http.close();
    await expectLater(
      client.fetch(
        MemeArchiveInfo(name: info.name, bytes: info.bytes, sha256: '0' * 64),
        await createHandoverSink(),
      ),
      throwsA(HandoverException.damaged),
    );
    client.close();
  });
}
