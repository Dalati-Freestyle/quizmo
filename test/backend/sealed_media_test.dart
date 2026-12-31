/// Media and meme pictures of encrypted internet rooms (#228): devices load
/// them, the server never sees a byte, a name or an id of them, and nobody
/// can open more than what is in the own view.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:quizmo/backend/fixed_blocks.dart';
import 'package:quizmo/backend/internet_server.dart';
import 'package:quizmo/backend/meme_blocks.dart';
import 'package:quizmo/backend/relay_host.dart';
import 'package:quizmo/backend/room_blocks.dart';
import 'package:quizmo/backend/web_client_bundle.dart';
import 'package:quizmo/core/crypto/library_key.dart';
import 'package:quizmo/core/crypto/streaming_aead.dart';
import 'package:quizmo/core/data/meme_archive.dart';
import 'package:quizmo/core/data/meme_store_writer_io.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/engine/session_access.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/block_protocol.dart';
import 'package:quizmo/core/net/media_cache.dart';
import 'package:quizmo/core/net/meme_lan_store.dart';
import 'package:quizmo/core/net/meme_server_store.dart';
import 'package:quizmo/core/net/quiz_client.dart';
import 'package:quizmo/core/net/relay_access.dart';
import 'package:quizmo/core/net/room_keys.dart';
import 'package:quizmo/core/net/sealed_media.dart';
import 'package:quizmo/core/net/sealed_meme_store.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

const _origin = 'https://quiz.example.com';

/// Notes everything the host and the server say to each other.
final class _Tap implements WebSocketChannel, WebSocketSink {
  _Tap(this._inner, this.text, this.binary);

  final WebSocketChannel _inner;
  final StringBuffer text;
  final BytesBuilder binary;

  @override
  Stream<dynamic> get stream => _inner.stream.map((dynamic frame) {
    text.writeln('$frame');
    return frame;
  });
  @override
  WebSocketSink get sink => this;
  @override
  void add(dynamic data) {
    data is List<int> ? binary.add(data) : text.writeln('$data');
    _inner.sink.add(data);
  }

  @override
  Future<void> close([int? closeCode, String? closeReason]) =>
      _inner.sink.close(closeCode, closeReason);
  @override
  Future<void> get ready => _inner.ready;
  @override
  int? get closeCode => _inner.closeCode;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _random = Random(1);

/// A sound file of [length] bytes with a real head.
Uint8List _sound(int length) => Uint8List.fromList([
  ...ascii.encode('ID3'),
  4,
  0,
  0,
  for (var i = 6; i < length; i++) _random.nextInt(256),
]);

/// A picture that does not compress, so parts of it are recognisable.
MemeImage _meme(int side) {
  final picture = img.Image(width: side, height: side);
  for (final pixel in picture) {
    pixel.setRgb(
      _random.nextInt(256),
      _random.nextInt(256),
      _random.nextInt(256),
    );
  }
  return MemeImage(
    asset: MediaAsset.upload(img.encodePng(picture), 'png'),
    name: 'Vorlage$side',
  );
}

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 400 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
  expect(done(), isTrue);
}

void main() {
  late Directory folder;
  late InternetServer server;
  late RelayHost host;
  late QuizEngineBloc engine;
  late Uint8List key;
  final text = StringBuffer();
  final binary = BytesBuilder();
  final clients = <QuizClient>[];

  Future<void> open(
    QuizEngineBloc game, {
    MemeLibrary? library,
    BlockLimits limits = const BlockLimits(),
    Future<MemeServerStore?> Function(Uri server)? fixedSets,
    bool hasFixed = true,
  }) async {
    engine = game;
    server = InternetServer(
      publicOrigin: Uri.parse(_origin),
      blocks: RoomBlocks(Directory('${folder.path}/rooms'), limits: limits),
      fixedBlocks: FixedBlocks(
        hasFixed ? Directory('${folder.path}/fixed') : null,
      ),
      webClient: InMemoryWebClientBundle({
        'index.html': Uint8List.fromList(utf8.encode('<html>quizmo</html>')),
      }),
    );
    final base = Uri.parse('http://127.0.0.1:${await server.start(port: 0)}');
    key = randomBytes(32);
    host = RelayHost(
      engine: engine,
      origin: base,
      roomKey: key,
      memeLibrary: library == null ? null : () async => library,
      fixedMemeSets: fixedSets == null ? null : () => fixedSets(base),
      connect: (uri) => _Tap(
        IOWebSocketChannel.connect(uri, headers: {'Origin': _origin}),
        text,
        binary,
      ),
    );
    await host.start();
    RoomKeys.use(host.endpoint!.publicUri!, key);
  }

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('quizmo');
    text.clear();
    binary.clear();
  });
  tearDown(() async {
    for (final client in clients) {
      await client.dispose();
    }
    clients.clear();
    RoomKeys.reset();
    await host.dispose();
    await engine.close();
    await server.close();
    await folder.delete(recursive: true);
  });

  Uri room() => host.endpoint!.publicUri!;

  Future<QuizClient> join(String name) async {
    final client = QuizClient(baseUri: room());
    clients.add(client);
    await client.connect(name: name, handshakeProbes: 1);
    return client;
  }

  /// Nothing the server got (frames, pieces, files) contains [bytes].
  Future<void> expectUnseen(Uint8List bytes) async {
    // Every place a copy would show, in the clear or as base64.
    final part = bytes.sublist(bytes.length ~/ 2, bytes.length ~/ 2 + 48);
    final frames = text.toString();
    for (var skip = 0; skip < 3; skip++) {
      expect(
        frames.contains(base64Encode(part.sublist(skip, skip + 45))),
        isFalse,
      );
    }
    final needle = latin1.decode(part);
    expect(latin1.decode(binary.toBytes()).contains(needle), isFalse);
    await for (final file in folder.list(recursive: true)) {
      if (file is! File) continue;
      expect(
        latin1.decode(await file.readAsBytes()).contains(needle),
        isFalse,
        reason: file.path,
      );
    }
  }

  group('question media', () {
    // Larger than one piece.
    final sound = MediaAsset.upload(_sound(5 * 1024 * 1024 + 11), 'mp3');
    final later = MediaAsset.upload(_sound(5000), 'mp3');

    Future<QuizClient> play() async {
      await open(
        QuizEngineBloc(
          questionBank: [
            TrueFalseQuestion(
              id: 'q',
              prompt: 'Welches Lied?',
              correctAnswer: true,
              media: [AudioAttachment(asset: sound)],
            ),
            TrueFalseQuestion(
              id: 'q2',
              prompt: 'Und dieses?',
              correctAnswer: true,
              media: [AudioAttachment(asset: later)],
            ),
          ],
        ),
      );
      final player = await join('Anna');
      engine
        ..add(const StartGameEvent())
        ..add(const StartRoundEvent('q'));
      await _until(() => engine.state.game.round.question?.id == 'q');
      return player;
    }

    test('arrive whole, and the server learns nothing', () async {
      final player = await play();
      final cache = SessionMediaCache(baseUri: player.mediaBaseUri);
      addTearDown(cache.dispose);
      final loaded = await cache.load(
        MediaAsset(id: sound.id, mimeType: sound.mimeType),
      );
      expect(loaded.bytes, sound.bytes);
      await expectUnseen(sound.bytes!);
      expect(text.toString(), isNot(contains(sound.id)));
      expect(
        text.toString(),
        isNot(contains(player.mediaBaseUri.queryParameters['access'])),
      );
    });

    test('a hidden medium stays hidden', () async {
      final player = await play();
      final answer = await fetchSessionMedia(
        http.Client(),
        player.mediaBaseUri,
        MediaAsset(id: later.id, mimeType: later.mimeType),
        start: 0,
        end: 100,
      );
      expect(answer.statusCode, 404);
    });

    test('an ordinary request gets nothing, not even a hint', () async {
      final player = await play();
      final plain = await http.get(
        sessionMediaUri(player.mediaBaseUri, sound),
        headers: {'range': 'bytes=0-10'},
      );
      expect(plain.statusCode, 404);
      expect(plain.bodyBytes, isEmpty);
    });

    test('a credential is asked for where the room wants one', () async {
      final player = await play();
      engine.access.configure(code: 'geheim-1234');
      Future<int> status(Uri base) async => (await fetchSessionMedia(
        http.Client(),
        base,
        MediaAsset(id: sound.id, mimeType: sound.mimeType),
        start: 0,
        end: 100,
      )).statusCode;
      expect(await status(player.mediaBaseUri), 206);
      expect(await status(room()), 403);
      expect(
        await status(
          player.mediaBaseUri.replace(queryParameters: {'access': 'falsch'}),
        ),
        403,
      );
    });
  });

  test('an answer is for one request of one device and unchanged', () async {
    final roomKey = randomBytes(32);
    final asset = 'a' * 64;
    Future<SealedMediaRequest> ask(String token) => SealedMediaRequest.create(
      roomKey,
      asset: asset,
      token: token,
      start: 0,
      end: 9,
    );
    final mine = await ask('mein');
    final query = await openMediaRequest(roomKey, mine.nonce, mine.sealed);
    expect(query!.asset, asset);
    expect(
      await openMediaRequest(randomBytes(32), mine.nonce, mine.sealed),
      isNull,
    );
    expect(await openMediaRequest(roomKey, 'b' * 64, mine.sealed), isNull);

    final digest = SessionAccess.digestCredential('mein');
    expect(query.who, mediaCredentialName(digest));
    final answers = SealedMediaAnswers(roomKey);
    final answer = await answers.seal(
      nonce: mine.nonce,
      credential: digest,
      asset: asset,
      status: 206,
      contentRange: 'bytes 0-9/10',
      bytes: Uint8List.fromList(List.generate(10, (i) => i)),
    );
    expect((await mine.open(answer)).bytes, List.generate(10, (i) => i));
    final other = await ask('fremd');
    await expectLater(other.open(answer), throwsA(isA<Exception>()));
    for (final at in [0, 20, answer.length - 1]) {
      final changed = Uint8List.fromList(answer)..[at] ^= 1;
      await expectLater(
        mine.open(changed),
        throwsA(isA<Exception>()),
        reason: 'byte $at',
      );
    }
  });

  group('memes', () {
    late MemeLibrary library;
    late QuizEngineBloc party;

    setUp(() {
      final (empty, set) = const MemeLibrary().createSet('Geheimes Set');
      library = empty.addToSet(set.id, [
        for (var i = 40; i < 60; i++) _meme(i),
      ]);
      party = QuizEngineBloc(
        meme: memePartyState(
          MemeFormat(
            sets: [library.sets[set.id]!.ref],
            rounds: 2,
            rerolls: 3,
            writeSeconds: 0,
            voteSeconds: 0,
          ),
          library,
        ),
      );
    });

    MemeState meme() => engine.state.game.meme!;

    LanMemeStore store(QuizClient client, {Duration? timeout}) {
      final result = LanMemeStore(
        room(),
        credential: () => null,
        grants: client.grants,
        timeout: timeout ?? const Duration(seconds: 20),
      );
      addTearDown(result.close);
      return result;
    }

    Future<(QuizClient, QuizClient, QuizClient)> start() async {
      final anna = await join('Anna');
      final ben = await join('Ben');
      final tv = QuizClient(baseUri: room());
      clients.add(tv);
      await tv.watch();
      for (final player in [anna, ben]) {
        engine.add(
          ReportMemeSetsEvent(playerId: player.playerId!, available: const []),
        );
      }
      engine.add(const StartMemeRoundEvent());
      await _until(() => meme().phase == MemePhase.writing);
      return (anna, ben, tv);
    }

    test('devices without the sets play, the server sees nothing', () async {
      await open(party, library: library);
      expect(host.carriesMemePictures, isTrue);
      engine.add(const SetMemeStreamingEvent(true));
      final (anna, ben, tv) = await start();
      final own = meme().assignments[anna.playerId]!;
      final others = meme().assignments[ben.playerId]!;

      expect(await store(anna).asset(own), library.images[own]!.asset.bytes);
      expect(
        await store(ben).asset(others),
        library.images[others]!.asset.bytes,
      );

      // Exactly the own view, however long it takes.
      await Future<void>.delayed(const Duration(milliseconds: 500));
      const wait = Duration(milliseconds: 10);
      for (final id in meme().templates.keys) {
        final granted = await anna.grants.of(id, timeout: wait);
        if (!meme().mayStream(anna.playerId!, id)) {
          expect(granted, isNull, reason: 'foreign template');
        }
        expect(await tv.grants.of(id, timeout: wait), isNull);
      }

      for (final MapEntry(key: player, value: id)
          in meme().assignments.entries) {
        engine.add(
          SubmitMemeEvent(
            playerId: player,
            entry: MemeEntry(imageId: id),
          ),
        );
      }
      await _until(() => meme().phase == MemePhase.voting);
      final stage = meme().currentEntry!.imageId;
      expect(await store(tv).asset(stage), library.images[stage]!.asset.bytes);
      final next = meme().entries[meme().votingOrder[1]]!.imageId;
      expect(await tv.grants.of(next, timeout: wait), isNull);

      for (final id in {own, others}) {
        await expectUnseen(library.images[id]!.asset.bytes!);
        expect(text.toString(), isNot(contains(id)));
      }
      expect(text.toString(), isNot(contains('Geheimes Set')));
      await for (final file in folder.list(recursive: true)) {
        for (final id in library.images.keys) {
          expect(file.path, isNot(contains(id)));
        }
      }
    });

    test('a full room ends it and tells the host', () async {
      await open(
        party,
        library: library,
        limits: const BlockLimits(roomBlocks: 1),
      );
      engine.add(const SetMemeStreamingEvent(true));
      final uploads = <MemeUploadState>[];
      host.memeUploads.listen(uploads.add);
      await start();
      await _until(() => !meme().streamed);
      expect(host.carriesMemePictures, isFalse);
      expect(uploads.last.stopped, BlockRefusal.roomFull);
    });

    /// A party whose set lies on a server only; the host's library is empty.
    Future<void> playFixed({required bool elsewhere}) async {
      final secret = LibraryKey.random();
      final set = library.sets.values.single;
      final zip = File('${folder.path}/in.quizmo-memes.zip')
        ..writeAsBytesSync(encodeMemeArchive(library, [set]));
      await importMemeStore(zip.path, '${folder.path}/fixed', key: secret);
      await zip.delete();
      late SealedMemeStore fixed;
      final sets = MemeServerSet(
        id: set.id,
        versionId: set.versionId,
        name: set.name,
        images: [for (final i in library.images.values) i.withoutData()],
      );
      final game = QuizEngineBloc(
        meme: memePartyState(
          MemeFormat(
            sets: [set.ref],
            rounds: 2,
            writeSeconds: 0,
            voteSeconds: 0,
          ),
          const MemeLibrary(),
          serverSets: {set.id: sets},
        ),
      );
      await party.close();
      InternetServer? other;
      if (elsewhere) {
        other = InternetServer(
          publicOrigin: Uri.parse('https://sets.example.com'),
          fixedBlocks: FixedBlocks(Directory('${folder.path}/fixed')),
          webClient: InMemoryWebClientBundle({'index.html': Uint8List(1)}),
        );
        addTearDown(other.close);
      }
      final away = other == null
          ? null
          : Uri.parse('http://127.0.0.1:${await other.start(port: 0)}');
      await open(
        game,
        library: const MemeLibrary(),
        // The other server has the folder; this one must not find it.
        hasFixed: !elsewhere,
        fixedSets: (server) async => fixed,
      );
      fixed = SealedMemeStore(
        access: RelayAccess(origin: away ?? host.origin),
        key: secret,
      );
      addTearDown(fixed.close);
      engine.add(const SetMemeStreamingEvent(true));
      final (anna, _, _) = await start();
      final own = meme().assignments[anna.playerId]!;
      expect(await store(anna).asset(own), library.images[own]!.asset.bytes);
      for (final id in meme().templates.keys) {
        if (meme().mayStream(anna.playerId!, id)) continue;
        expect(
          await anna.grants.of(id, timeout: const Duration(milliseconds: 10)),
          isNull,
        );
      }
      await expectUnseen(library.images[own]!.asset.bytes!);
      expect(text.toString(), isNot(contains(own)));
      expect(text.toString(), isNot(contains('Geheimes Set')));
      expect(text.toString(), isNot(contains(secret.text)));
    }

    test('fixed sets of the server are shown without an upload', () async {
      await playFixed(elsewhere: false);
      expect(binary.length, 0);
      expect(
        Directory('${folder.path}/rooms')
            .listSync(recursive: true)
            .whereType<File>(),
        isEmpty,
      );
    });

    test('fixed sets of another server go through the room', () async {
      await playFixed(elsewhere: true);
      expect(binary.length, greaterThan(0));
    });

    test('nothing is uploaded when every device has the sets', () async {
      await open(party, library: library);
      engine.add(const SetMemeStreamingEvent(true));
      final anna = await join('Anna');
      engine.add(
        ReportMemeSetsEvent(playerId: anna.playerId!, available: meme().sets),
      );
      await _until(() => meme().missingSets[anna.playerId] != null);
      final needed = memesToUpload(meme(), [anna.playerId!], screens: false);
      expect(needed.now, isEmpty);
      expect(needed.ahead, isEmpty);
    });
  });

  test('a device may open what its view shows, nothing else', () async {
    final templates = [for (var i = 10; i < 30; i++) _meme(i)];
    const set = MemeSetRef(id: 'a', versionId: 'v', name: 'A');
    final game = QuizEngineBloc(
      meme: MemeState.start(
        const MemeFormat(
          sets: [set],
          rounds: 2,
          writeSeconds: 0,
          voteSeconds: 0,
        ),
        templates,
      ),
    );
    addTearDown(game.close);
    await open(QuizEngineBloc());
    MemeState meme() => game.state.game.meme!;
    void check() {
      for (final player in ['p1', 'p2', 'p3']) {
        expect(memesInView(meme().personalizedFor(player)), {
          for (final template in templates)
            if (meme().mayStream(player, template.id)) template.id,
        });
      }
      expect(memesInView(meme().forGuests()), {
        for (final template in templates)
          if (meme().mayShowOnTv(template.id)) template.id,
      });
    }

    Future<void> send(QuizEngineEvent event) async {
      game.add(event);
      await pumpEventQueue();
      check();
    }

    game
      ..add(const SetMemeStreamingEvent(true))
      ..add(const SetMemeFinaleEvent(plays: true, points: 0));
    for (final id in ['p1', 'p2', 'p3']) {
      await send(PlayerJoinedEvent(Player(id: id, name: id)));
    }
    for (var round = 0; round < 2; round++) {
      await send(const StartMemeRoundEvent());
      expect(meme().phase, MemePhase.writing);
      for (final MapEntry(key: player, value: id)
          in meme().assignments.entries) {
        await send(
          SubmitMemeEvent(
            playerId: player,
            entry: MemeEntry(imageId: id, texts: const ['x']),
          ),
        );
      }
      for (var i = 0; i < 3; i++) {
        await send(const NextMemeEvent());
      }
      expect(meme().phase, isNot(MemePhase.voting));
    }
    // The finale (#245) shows memes of the rounds played, of both rounds.
    await send(const StartMemeRoundEvent());
    expect(meme().phase, MemePhase.finaleShow);
    while (meme().phase != MemePhase.finaleResult) {
      expect(
        memesToUpload(meme(), const ['p1'], screens: true).now.toSet(),
        containsAll([
          for (final result in meme().finaleMemes) result.entry.imageId,
        ]),
      );
      await send(const NextMemeFinaleEvent());
    }
  });
}
