/// The encrypted blocks of a room on the server (#228): only its host
/// writes, limits hold, and nothing outlives the room.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:quizmo/backend/internet_server.dart';
import 'package:quizmo/backend/room_blocks.dart';
import 'package:quizmo/backend/web_client_bundle.dart';
import 'package:quizmo/core/crypto/media_vault.dart';
import 'package:quizmo/core/crypto/streaming_aead.dart';
import 'package:quizmo/core/net/block_protocol.dart';
import 'package:quizmo/core/net/block_uploader.dart';
import 'package:quizmo/core/net/retry_backoff.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

const _origin = 'https://quiz.example.com';

final class _Host {
  _Host(this.socket, this.room, this.key);
  final WebSocketChannel socket;
  final String room;
  final String key;
}

void main() {
  late Directory folder;
  late InternetServer server;
  late Uri base;

  Future<void> open({
    BlockLimits limits = const BlockLimits(),
    Duration grace = const Duration(minutes: 5),
    int port = 0,
  }) async {
    server = InternetServer(
      publicOrigin: Uri.parse(_origin),
      hostGrace: grace,
      blocks: RoomBlocks(Directory('${folder.path}/rooms'), limits: limits),
      webClient: InMemoryWebClientBundle({
        'index.html': Uint8List.fromList(utf8.encode('<html>quizmo</html>')),
      }),
    );
    base = Uri.parse('http://127.0.0.1:${await server.start(port: port)}');
  }

  setUp(() async => folder = await Directory.systemTemp.createTemp('quizmo'));
  tearDown(() async {
    await server.close();
    await folder.delete(recursive: true);
  });

  WebSocketChannel socket(String path) => IOWebSocketChannel.connect(
    base.replace(scheme: 'ws', path: path),
    headers: {'Origin': _origin},
  );

  Future<_Host> host([String? resume]) async {
    final channel = socket('/relay/host');
    final frames = StreamIterator(channel.stream);
    Future<Map<String, dynamic>> next() async {
      await frames.moveNext();
      return jsonDecode(frames.current as String) as Map<String, dynamic>;
    }

    var room = await next();
    expect(room['blocks'], isTrue);
    final key = resume ?? room['key'] as String;
    if (resume != null) {
      channel.sink.add(jsonEncode({'type': 'resume', 'key': resume}));
      room = await next();
    }
    addTearDown(() => unawaited(channel.sink.close()));
    return _Host(channel, room['room'] as String, key);
  }

  BlockUploader uploader(
    String? Function() key, {
    void Function(BlockUploadProgress)? onProgress,
  }) {
    final result = BlockUploader(
      connect: () => socket('/$kBlockUploadPath'),
      roomKey: key,
      onProgress: onProgress,
      backoff: RetryBackoff(
        base: const Duration(milliseconds: 20),
        max: const Duration(milliseconds: 100),
      ),
    );
    addTearDown(result.close);
    return result;
  }

  Future<http.Response> load(
    String room,
    String block, [
    Map<String, String>? headers,
  ]) => http.get(
    base.replace(path: '/rooms/$room/blocks/$block'),
    headers: headers,
  );

  int filesLeft() => Directory('${folder.path}/rooms').existsSync()
      ? Directory('${folder.path}/rooms')
            .listSync(recursive: true)
            .whereType<File>()
            .length
      : 0;

  Future<void> until(bool Function() done) async {
    final limit = DateTime.now().add(const Duration(seconds: 20));
    while (!done()) {
      if (DateTime.now().isAfter(limit)) fail('Waited too long');
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  test('a picture and a sound go through the same store and back', () async {
    await open();
    final h = await host();
    final progress = <BlockUploadProgress>[];
    final up = uploader(() => h.key, onProgress: progress.add);
    final vault = MediaVault.random();
    for (final (bytes, type) in [
      (randomBytes(1500000), 'image/webp'),
      (randomBytes(3000), 'audio/mpeg'),
    ]) {
      final (:grant, :block) = await vault.seal(bytes, mimeType: type);
      expect(await up.upload(grant.blockId, () async => block), isNull);
      final answer = await load(h.room, grant.blockId);
      expect(answer.statusCode, 200);
      expect(answer.headers['content-type'], 'application/octet-stream');
      expect(await grant.open(answer.bodyBytes), bytes);
      final part = await load(h.room, grant.blockId, {
        'range': 'bytes=100-199',
      });
      expect(part.statusCode, 206);
      expect(part.bodyBytes, block.sublist(100, 200));
    }
    expect(progress.any((p) => p.sentBytes > 0), isTrue);
    expect(progress.last.waiting, 0);
    // The names on disk say nothing.
    expect(
      Directory('${folder.path}/rooms')
          .listSync(recursive: true)
          .map((e) => e.uri.pathSegments.lastWhere((s) => s.isNotEmpty)),
      everyElement(matches(r'^\d+$')),
    );
  });

  test('only the host of the room may upload', () async {
    await open();
    final h = await host();
    for (final hello in [
      {'type': 'room', 'key': h.room},
      {'type': 'room', 'key': 'x' * 43},
      {'type': 'block', 'id': MediaVault.newBlockId(), 'bytes': 3},
    ]) {
      final channel = socket('/$kBlockUploadPath');
      channel.sink.add(jsonEncode(hello));
      expect(await channel.stream.toList(), isEmpty);
    }
    final foreign = await http.get(
      base.replace(path: '/$kBlockUploadPath'),
      headers: {'Origin': 'https://evil.example'},
    );
    expect(foreign.statusCode, 403);
  });

  test('unknown, deleted and foreign blocks look the same', () async {
    await open();
    final (a, b) = (await host(), await host());
    final up = uploader(() => a.key);
    final (kept, gone) = (MediaVault.newBlockId(), MediaVault.newBlockId());
    await up.upload(kept, () async => randomBytes(100));
    await up.upload(gone, () async => randomBytes(100));
    up.delete([gone]);
    await until(() => server.blocks!.bytes == 100);
    final answers = [
      await load(a.room, gone),
      await load(a.room, MediaVault.newBlockId()),
      await load(b.room, kept),
      await load('AbCdEfGhIjKlMnOpQrStUvWxYz012345', kept),
      await load(a.room, 'no-id'),
    ];
    Map<String, String> plain(http.Response r) =>
        {...r.headers}..remove('date');
    expect({for (final r in answers) r.statusCode}, {404});
    expect({for (final r in answers) '${r.body} ${plain(r)}'}, hasLength(1));
    expect((await load(a.room, kept)).statusCode, 200);
  });

  test('every limit is told and gives its space back', () async {
    await open(
      limits: const BlockLimits(
        blockBytes: 1000,
        roomBytes: 1500,
        roomBlocks: 3,
        serverBytes: 2000,
      ),
    );
    final (a, b) = (await host(), await host());
    final (upA, upB) = (uploader(() => a.key), uploader(() => b.key));
    Future<BlockRefusal?> put(BlockUploader up, int bytes, [String? id]) => up
        .upload(id ?? MediaVault.newBlockId(), () async => randomBytes(bytes));
    expect(await put(upA, 1001), BlockRefusal.tooLarge);
    final first = MediaVault.newBlockId();
    expect(await put(upA, 1000, first), isNull);
    expect(await put(upA, 600), BlockRefusal.roomFull);
    expect(await put(upB, 1000), isNull);
    expect(await put(upA, 100), BlockRefusal.serverFull);
    upA.delete([first]);
    expect(await put(upA, 100), isNull);
    expect(await put(upA, 100), isNull);
    expect(await put(upA, 100), isNull);
    expect(await put(upA, 100), BlockRefusal.roomFull);
    expect(server.blocks!.bytes, 1300);
  });

  test('an upload that breaks off leaves nothing behind', () async {
    await open();
    final h = await host();
    final channel = socket('/$kBlockUploadPath');
    final frames = StreamIterator(channel.stream);
    channel.sink.add(jsonEncode({'type': 'room', 'key': h.key}));
    await frames.moveNext();
    final id = MediaVault.newBlockId();
    channel.sink.add(jsonEncode({'type': 'block', 'id': id, 'bytes': 100000}));
    await frames.moveNext();
    channel.sink.add(randomBytes(60000));
    await until(() => server.blocks!.bytes == 100000);
    expect((await load(h.room, id)).statusCode, 404);
    await channel.sink.close();
    await until(() => server.blocks!.bytes == 0 && filesLeft() == 0);
  });

  test(
    'the end of a room deletes its blocks, a lost host keeps them',
    () async {
      await open();
      final h = await host();
      var up = uploader(() => h.key);
      final id = MediaVault.newBlockId();
      await up.upload(id, () async => randomBytes(500));
      await h.socket.sink.close();
      await until(() => server.roomCount == 0);
      expect((await load(h.room, id)).statusCode, 200);
      final back = await host(h.key);
      expect(back.room, h.room);
      expect((await load(h.room, id)).statusCode, 200);
      back.socket.sink.add('{"type":"end"}');
      await until(() => server.blocks!.bytes == 0 && filesLeft() == 0);
      expect((await load(h.room, id)).statusCode, 404);
    },
  );

  test('a host that stays away loses its blocks', () async {
    await open(grace: Duration.zero);
    final h = await host();
    await uploader(() => h.key)
        .upload(MediaVault.newBlockId(), () async => randomBytes(500));
    await h.socket.sink.close();
    // The reaper runs every 15 seconds.
    await until(() => server.blocks!.bytes == 0 && filesLeft() == 0);
  });

  test('after a restart the host uploads again under the same ids', () async {
    // What a crash left behind is gone with the start.
    await File('${folder.path}/rooms/7/0')
        .create(recursive: true)
        .then((file) => file.writeAsBytes([1, 2, 3]));
    await open();
    expect(filesLeft(), 0);
    final h = await host();
    final up = uploader(() => h.key);
    final id = MediaVault.newBlockId();
    final bytes = randomBytes(5000);
    await up.upload(id, () async => bytes);
    final port = base.port;
    await server.close();
    expect(filesLeft(), 0);
    await open(port: port);
    await host(h.key);
    up.resume();
    await until(() => server.blocks!.bytes == 5000);
    expect((await load(h.room, id)).bodyBytes, bytes);
  });

  test('more downloads than allowed wait for their turn', () async {
    await open(limits: const BlockLimits(downloadsPerRoom: 2));
    final h = await host();
    final id = MediaVault.newBlockId();
    final bytes = randomBytes(400000);
    await uploader(() => h.key).upload(id, () async => bytes);
    final all = await Future.wait([
      for (var i = 0; i < 20; i++) load(h.room, id),
    ]);
    expect(all.every((r) => r.bodyBytes.length == bytes.length), isTrue);
  });

  test('the setting is checked', () {
    expect(BlockLimits.fromSetting(null)!.serverBytes, 4 << 30);
    expect(BlockLimits.fromSetting('100')!.serverBytes, 100 << 20);
    expect(BlockLimits.fromSetting('0'), isNull);
    for (final bad in ['-1', '4 GB', '1.5']) {
      expect(() => BlockLimits.fromSetting(bad), throwsArgumentError);
    }
    // tearDown closes a server.
    server = InternetServer(
      publicOrigin: Uri.parse(_origin),
      webClient: InMemoryWebClientBundle(const {}),
    );
  });
}
