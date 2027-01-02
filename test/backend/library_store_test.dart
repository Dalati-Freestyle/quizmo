/// The write interface for the fixed meme sets (#260), asked over HTTP like an
/// app or a bot does.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:quizmo/backend/fixed_blocks.dart';
import 'package:quizmo/backend/internet_server.dart';
import 'package:quizmo/backend/library_store.dart';
import 'package:quizmo/backend/web_client_bundle.dart';

const _token = 'abcdefghijklmnopqrstuvwxyz-0123456789';
const _bot = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ_0123456789';
String _id(int n) => n.toString().padLeft(43, 'A');

void main() {
  late Directory folder;
  late InternetServer server;
  late Uri base;
  var now = DateTime.now();

  Future<void> start({
    String? tokens = 'laptop:$_token, bot:$_bot',
    int total = 1000,
    int block = 400,
  }) async {
    final writers = LibraryWriters.fromSetting(tokens);
    server = InternetServer(
      publicOrigin: Uri.parse('https://quiz.example.com'),
      fixedBlocks: FixedBlocks(folder),
      library: writers == null
          ? null
          : LibraryStore(
              folder,
              writers: writers,
              maxTotalBytes: total,
              maxBlockBytes: block,
              now: () => now,
            ),
      webClient: InMemoryWebClientBundle({'index.html': Uint8List(1)}),
    );
    base = Uri.parse('http://127.0.0.1:${await server.start(port: 0)}');
  }

  setUp(() async {
    now = DateTime.now();
    folder = await Directory.systemTemp.createTemp('quizmo-library');
  });
  tearDown(() async {
    await server.close();
    await folder.delete(recursive: true);
  });

  Future<http.Response> ask(
    String method,
    String path, {
    List<int>? body,
    String? token = _token,
    Map<String, String> headers = const {},
  }) async {
    final request = http.Request(method, base.replace(path: path))
      ..headers.addAll({
        if (token != null) 'authorization': 'Bearer $token',
        ...headers,
      });
    if (body != null) request.bodyBytes = body;
    return http.Response.fromStream(await request.send());
  }

  Future<http.Response> create(String id, List<int> body) =>
      ask('PUT', '/library/$id', body: body, headers: {'if-none-match': '*'});
  Future<http.Response> replace(String id, List<int> body, String tag) =>
      ask('PUT', '/library/$id', body: body, headers: {'if-match': tag});
  List<String> files() => [
    for (final file in folder.listSync().whereType<File>())
      file.uri.pathSegments.last,
  ]..sort();

  test(
    'a new block can be played at once and is replaced by version',
    () async {
      await start();
      expect((await create(_id(1), [1, 2])).statusCode, 201);
      expect((await create(_id(1), [3])).statusCode, 412);
      final read = await ask('GET', '/library/${_id(1)}');
      expect(read.bodyBytes, [1, 2]);
      expect(read.headers['cache-control'], contains('no-transform'));
      final tag = read.headers['etag']!;
      expect((await ask('GET', '/blocks/${_id(1)}', token: null)).bodyBytes, [
        1,
        2,
      ]);

      expect((await replace(_id(1), [4], tag)).statusCode, 204);
      expect((await replace(_id(1), [5], tag)).statusCode, 412);
      expect((await replace(_id(2), [5], tag)).statusCode, 412);
      expect((await ask('GET', '/blocks/${_id(1)}')).bodyBytes, [4]);
      expect(files(), [_id(1)]);
    },
  );

  test('only one of many simultaneous changes wins', () async {
    await start();
    await create(_id(1), [0]);
    final tag = (await ask('GET', '/library/${_id(1)}')).headers['etag']!;
    final answers = await Future.wait([
      for (var i = 1; i <= 12; i++) replace(_id(1), [i], tag),
    ]);
    expect(answers.where((a) => a.statusCode == 204), hasLength(1));
    expect(answers.where((a) => a.statusCode == 412), hasLength(11));
    final created = await Future.wait([
      for (var i = 1; i <= 8; i++) create(_id(2), [i]),
    ]);
    expect(created.where((a) => a.statusCode == 201), hasLength(1));
  });

  test('conditions, ids and methods', () async {
    await start();
    expect((await ask('PUT', '/library/${_id(1)}', body: [1])).statusCode, 428);
    for (final id in ['catalog.json', '..%2Fx', 'versions/${_id(1)}']) {
      expect((await create(id, [1])).statusCode, 404, reason: id);
    }
    expect((await create(_id(1), [])).statusCode, 400);
    expect((await ask('POST', '/library/${_id(1)}')).statusCode, 405);
    expect((await ask('GET', '/library/${_id(1)}')).statusCode, 404);
    expect(files(), isEmpty);
  });

  test('without a right token nothing is read or written', () async {
    await start();
    await create(_id(1), [1]);
    for (final token in [null, '', 'x', '${_token}x', _token.toUpperCase()]) {
      for (final method in ['GET', 'HEAD', 'PUT', 'DELETE']) {
        final answer = await ask(
          method,
          '/library/${_id(1)}',
          token: token,
          body: method == 'PUT' ? [9] : null,
          headers: {'if-none-match': '*'},
        );
        expect(answer.statusCode, 401);
        expect(answer.headers['etag'], isNull);
      }
    }
    expect((await ask('GET', '/library/', token: null)).statusCode, 401);
    // Every writer has an own token.
    expect((await ask('GET', '/library/', token: _bot)).statusCode, 200);
    for (var i = 0; i < 60; i++) {
      await ask('GET', '/library/', token: 'wrong');
    }
    expect((await ask('GET', '/library/', token: 'wrong')).statusCode, 429);
    // Somebody who guesses locks nobody else out.
    expect((await ask('GET', '/library/')).statusCode, 200);
  });

  test('without tokens there is no such interface', () async {
    await start(tokens: ' ');
    expect((await ask('GET', '/library/')).statusCode, 404);
    expect((await create(_id(1), [1])).statusCode, 404);
    expect(files(), isEmpty);
  });

  test('limits for a block and for all of them', () async {
    await start();
    expect((await create(_id(1), Uint8List(401))).statusCode, 413);
    // Without a declared size as well.
    final chunked =
        http.StreamedRequest('PUT', base.replace(path: '/library/${_id(1)}'))
          ..headers.addAll({
            'authorization': 'Bearer $_token',
            'if-none-match': '*',
          });
    chunked.sink.add(Uint8List(401));
    unawaited(chunked.sink.close());
    expect((await chunked.send()).statusCode, 413);

    final answers = await Future.wait([
      for (var i = 0; i < 6; i++) create(_id(i), Uint8List(300)),
    ]);
    final stored = answers.where((a) => a.statusCode == 201).length;
    expect(stored, inInclusiveRange(1, 3));
    expect(answers.where((a) => a.statusCode == 507).length, 6 - stored);
    final overview = jsonDecode(
      (await ask('GET', '/library/')).body,
    ) as Map<String, dynamic>;
    expect(overview['used'], stored * 300);
    expect(overview['limit'], 1000);
    expect(overview['blocks'], hasLength(stored));
    expect(files(), hasLength(stored));
  });

  test('the space is right after replacing', () async {
    await start();
    await create(_id(1), Uint8List(400));
    await create(_id(2), Uint8List(400));
    expect((await create(_id(3), Uint8List(201))).statusCode, 507);
    final tag = (await ask('GET', '/library/${_id(1)}')).headers['etag']!;
    expect((await replace(_id(1), Uint8List(100), tag)).statusCode, 204);
    expect((await create(_id(3), Uint8List(300))).statusCode, 201);
    expect((await create(_id(4), Uint8List(201))).statusCode, 507);
    expect((await create(_id(4), Uint8List(200))).statusCode, 201);
  });

  test('an aborted upload leaves nothing behind', () async {
    await start();
    final socket = await Socket.connect('127.0.0.1', base.port);
    socket.write(
      'PUT /library/${_id(1)} HTTP/1.1\r\nhost: x\r\n'
      'authorization: Bearer $_token\r\nif-none-match: *\r\n'
      'content-length: 300\r\n\r\nhalf',
    );
    await socket.flush();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    socket.destroy();
    for (var i = 0; i < 50 && files().isNotEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(files(), isEmpty);
    // Its space is free again.
    for (var i = 1; i <= 2; i++) {
      expect((await create(_id(i), Uint8List(400))).statusCode, 201);
    }

    await server.close();
    File('${folder.path}/7.upload').writeAsBytesSync([1]);
    await start();
    expect(files(), [_id(1), _id(2)]);
  });

  test('a removed block stays for running games until the next day', () async {
    await start();
    await create(_id(1), [1]);
    // Just written: a set that needs it may be on its way.
    expect((await ask('DELETE', '/library/${_id(1)}')).statusCode, 409);
    now = now.add(const Duration(hours: 25));
    expect((await ask('DELETE', '/library/${_id(1)}')).statusCode, 204);
    expect((await ask('DELETE', '/library/${_id(1)}')).statusCode, 404);
    expect((await ask('GET', '/library/${_id(1)}')).statusCode, 404);
    expect((await ask('GET', '/blocks/${_id(1)}')).statusCode, 200);

    // Uploaded again meanwhile: it stays.
    await server.library!.sweep();
    expect((await create(_id(1), [1])).statusCode, 201);
    now = now.add(const Duration(hours: 25));
    await server.library!.sweep();
    expect((await ask('GET', '/blocks/${_id(1)}')).statusCode, 200);

    now = now.add(const Duration(hours: 25));
    expect((await ask('DELETE', '/library/${_id(1)}')).statusCode, 204);
    now = now.add(const Duration(hours: 25));
    await server.library!.sweep();
    expect((await ask('GET', '/blocks/${_id(1)}')).statusCode, 404);
    expect(files(), isEmpty);
  });

  test('the last versions of a replaced block are kept', () async {
    await start();
    await create(_id(1), [0]);
    for (var i = 1; i <= 25; i++) {
      final tag = (await ask('GET', '/library/${_id(1)}')).headers['etag']!;
      now = now.add(const Duration(seconds: 1));
      expect((await replace(_id(1), [i], tag)).statusCode, 204);
    }
    final kept = [
      ...Directory('${folder.path}/versions').listSync().whereType<File>(),
    ]..sort((a, b) => a.path.compareTo(b.path));
    expect(kept, hasLength(20));
    expect(kept.last.readAsBytesSync(), [24]);
    expect(kept.first.readAsBytesSync(), [5]);
  });

  test('the settings of the server are checked', () async {
    await start();
    for (final wrong in [
      _token,
      'laptop:short',
      'a b:$_token',
      'a:$_token,a:$_bot',
      'a:$_token;b',
    ]) {
      expect(
        () => LibraryWriters.fromSetting(wrong),
        throwsA(
          isA<ArgumentError>().having(
            (error) => '$error',
            'text',
            isNot(contains(_token)),
          ),
        ),
      );
    }
    expect(LibraryStore.bytesFromSetting(null), 10 * 1024 * 1024 * 1024);
    expect(LibraryStore.bytesFromSetting('2'), 2 * 1024 * 1024 * 1024);
    for (final wrong in ['0', 'x', '-1', '1.5']) {
      expect(() => LibraryStore.bytesFromSetting(wrong), throwsArgumentError);
    }
  });
}
