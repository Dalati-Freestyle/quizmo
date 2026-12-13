@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:quizmo/backend/internet_server.dart';
import 'package:quizmo/backend/meme_store_routes.dart';
import 'package:quizmo/backend/web_client_bundle.dart';

void main() {
  const allowedOrigin = 'https://quiz.example.com';
  const png = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  final pngId = 'a' * 64;
  final videoId = 'b' * 64;
  final emptyId = 'c' * 64;
  // An MP4 start ("ftyp" box) followed by a recognisable byte pattern.
  final video = Uint8List.fromList([
    0, 0, 0, 24, ...ascii.encode('ftypisom'), //
    for (var i = 0; i < 200000; i++) i % 251,
  ]);
  const catalog =
      '{"version":1,"sets":[{"id":"classics","versionId":"v1","name":"Klassiker ä","count":2}]}';
  const set =
      '{"id":"classics","versionId":"v1","name":"Klassiker ä","images":[]}';

  late Directory temp;
  late Directory store;
  late InternetServer server;
  late Uri base;

  Future<void> serve(Directory? directory) async {
    server = InternetServer(
      publicOrigin: Uri.parse(allowedOrigin),
      memeStore: MemeStoreRoutes(directory),
      webClient: InMemoryWebClientBundle({
        'index.html': Uint8List.fromList(utf8.encode('<html>quizmo</html>')),
      }),
    );
    base = Uri.parse('http://127.0.0.1:${await server.start(port: 0)}');
  }

  Uri at(String path) => Uri.parse('$base$path');

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('quizmo-meme-store-test');
    store = Directory('${temp.path}/memes');
    await Directory('${store.path}/sets').create(recursive: true);
    await Directory('${store.path}/i').create();
    await File('${store.path}/catalog.json').writeAsString(catalog);
    await File('${store.path}/sets/classics.json').writeAsString(set);
    await File('${store.path}/i/$pngId').writeAsBytes([...png, 1, 2, 3]);
    await File('${store.path}/i/$videoId').writeAsBytes(video);
    await File('${store.path}/i/$emptyId').writeAsBytes(const []);
    // Must never be reachable through the routes.
    await File('${temp.path}/secret.json').writeAsString('{"secret":true}');
    await File('${store.path}/i/notes.txt').writeAsString('not an asset');
  });

  tearDown(() async {
    await server.close();
    await temp.delete(recursive: true);
  });

  test('the catalog is empty without a store', () async {
    for (final directory in [null, Directory('${temp.path}/missing')]) {
      await serve(directory);
      final response = await http.get(at('/memes/catalog'));
      expect(response.statusCode, 200);
      expect(response.body, '{"version":1,"sets":[]}');
      expect(
        response.headers['content-type'],
        'application/json; charset=utf-8',
      );
      expect(response.headers['cache-control'], 'no-cache');
      expect((await http.get(at('/memes/sets/classics'))).statusCode, 404);
      expect((await http.get(at('/memes/i/$pngId'))).statusCode, 404);
      await server.close();
    }
    await serve(null);
  });

  test('catalog and sets come from the store with the relay headers', () async {
    await serve(store);
    final response = await http.get(at('/memes/catalog'));
    expect(response.statusCode, 200);
    expect(response.body, catalog);
    expect(response.headers['content-type'], 'application/json; charset=utf-8');
    expect(response.headers['cache-control'], 'no-cache');
    expect(
      response.headers['content-length'],
      '${utf8.encode(catalog).length}',
    );
    expect(response.headers['x-content-type-options'], 'nosniff');
    expect(response.headers['cross-origin-resource-policy'], 'same-origin');

    final classics = await http.get(at('/memes/sets/classics'));
    expect(classics.statusCode, 200);
    expect(classics.body, set);
    expect(classics.headers['content-type'], 'application/json; charset=utf-8');
    expect(classics.headers['cache-control'], 'no-cache');

    final head = await http.head(at('/memes/sets/classics'));
    expect(head.statusCode, 200);
    expect(head.body, isEmpty);
    expect(head.headers['content-length'], '${utf8.encode(set).length}');

    // The access key of an invitation link does not disturb the routes.
    expect((await http.get(at('/memes/catalog?quizmo_key=abc'))).body, catalog);
  });

  test('unknown sets, invalid ids and traversal attempts are 404', () async {
    await serve(store);
    for (final path in [
      '/memes/sets/unknown',
      '/memes/sets/classics.json',
      '/memes/sets/${'x' * 65}',
      '/memes/sets/',
      '/memes/sets/classics/',
      '/memes/sets/..%2F..%2Fsecret',
      '/memes/sets/..%5C..%5Csecret',
      '/memes/sets/%2E%2E%2Fcatalog',
      '/memes/sets/classics%00',
      '/memes/i/..%2Fcatalog.json',
      '/memes/i/..%2F..%2F..%2Fsecret.json',
      '/memes/i/notes.txt',
      '/memes/i/${pngId.toUpperCase()}',
      '/memes/i/${'a' * 63}',
      '/memes/i/${'a' * 65}',
      '/memes/i/${'a' * 63}g',
      '/memes/i/$pngId/',
      '/memes/i/$pngId/extra',
      '/memes/i',
      '/memes/catalog.json',
      '/memes/catalog/extra',
      '/memes',
      '/memes/',
      '/memes/unknown',
    ]) {
      final response = await http.get(at(path));
      expect(response.statusCode, 404, reason: path);
      expect(response.body, isNot(contains('secret')), reason: path);
      expect(response.body, isNot(contains('quizmo')), reason: path);
    }
  });

  test('only GET and HEAD from the own origin are answered', () async {
    await serve(store);
    for (final path in ['/memes/catalog', '/memes/i/$pngId']) {
      final post = await http.post(at(path), body: 'x');
      expect(post.statusCode, 405, reason: path);
      expect(post.headers['allow'], 'GET, HEAD');
      expect((await http.delete(at(path))).statusCode, 405, reason: path);
      expect(
        (await http.get(
          at(path),
          headers: {'origin': 'https://evil.example'},
        )).statusCode,
        403,
        reason: path,
      );
      expect(
        (await http.get(
          at(path),
          headers: {'origin': allowedOrigin},
        )).statusCode,
        200,
        reason: path,
      );
    }
  });

  test('a picture is streamed with cache headers and its type', () async {
    await serve(store);
    final response = await http.get(at('/memes/i/$pngId'));
    expect(response.statusCode, 200);
    expect(response.bodyBytes, [...png, 1, 2, 3]);
    expect(response.headers['content-type'], 'image/png');
    expect(response.headers['content-length'], '11');
    expect(response.headers['accept-ranges'], 'bytes');
    expect(response.headers['etag'], '"$pngId"');
    expect(
      response.headers['cache-control'],
      'private, max-age=31536000, immutable',
    );
    expect(response.headers['x-content-type-options'], 'nosniff');

    final head = await http.head(at('/memes/i/$videoId'));
    expect(head.statusCode, 200);
    expect(head.bodyBytes, isEmpty);
    expect(head.headers['content-type'], 'video/mp4');
    expect(head.headers['content-length'], '${video.length}');
    expect(head.headers['accept-ranges'], 'bytes');

    // Larger than one piece read from disk.
    final whole = await http.get(at('/memes/i/$videoId'));
    expect(whole.statusCode, 200);
    expect(whole.bodyBytes, video);

    final empty = await http.get(at('/memes/i/$emptyId'));
    expect(empty.statusCode, 200);
    expect(empty.bodyBytes, isEmpty);
    expect(empty.headers['content-type'], 'application/octet-stream');
  });

  test('a single byte range is served for videos', () async {
    await serve(store);
    Future<http.Response> range(String value, {String? id}) =>
        http.get(at('/memes/i/${id ?? videoId}'), headers: {'range': value});
    final length = video.length;

    var response = await range('bytes=10-19');
    expect(response.statusCode, 206);
    expect(response.bodyBytes, video.sublist(10, 20));
    expect(response.headers['content-range'], 'bytes 10-19/$length');
    expect(response.headers['content-length'], '10');
    expect(response.headers['content-type'], 'video/mp4');
    expect(response.headers['etag'], '"$videoId"');

    // Across the pieces read from disk.
    response = await range('bytes=65000-140000');
    expect(response.statusCode, 206);
    expect(response.bodyBytes, video.sublist(65000, 140001));

    response = await range('bytes=${length - 5}-');
    expect(response.statusCode, 206);
    expect(response.bodyBytes, video.sublist(length - 5));
    expect(
      response.headers['content-range'],
      'bytes ${length - 5}-${length - 1}/$length',
    );

    response = await range('bytes=-7');
    expect(response.statusCode, 206);
    expect(response.bodyBytes, video.sublist(length - 7));

    // An end behind the file is shortened.
    response = await range('bytes=0-${length + 100}');
    expect(response.statusCode, 206);
    expect(response.bodyBytes, video);
    expect(response.headers['content-range'], 'bytes 0-${length - 1}/$length');

    for (final unsatisfiable in [
      'bytes=$length-',
      'bytes=${length + 5}-9999999',
      'bytes=-0',
    ]) {
      response = await range(unsatisfiable);
      expect(response.statusCode, 416, reason: unsatisfiable);
      expect(response.headers['content-range'], 'bytes */$length');
      expect(response.bodyBytes, isEmpty);
    }
    expect((await range('bytes=0-', id: emptyId)).statusCode, 416);

    // Not one well-formed byte range: ignored, the whole file is sent.
    for (final ignored in [
      'bytes=0-1,5-6',
      'items=0-5',
      'bytes=9-2',
      'bytes=-',
    ]) {
      response = await range(ignored);
      expect(response.statusCode, 200, reason: ignored);
      expect(response.bodyBytes.length, length, reason: ignored);
    }

    // If-Range with another validator sends everything.
    response = await http.get(
      at('/memes/i/$videoId'),
      headers: {'range': 'bytes=0-9', 'if-range': '"other"'},
    );
    expect(response.statusCode, 200);
    response = await http.get(
      at('/memes/i/$videoId'),
      headers: {'range': 'bytes=0-9', 'if-range': '"$videoId"'},
    );
    expect(response.statusCode, 206);
  });

  test('if-none-match is answered with 304', () async {
    await serve(store);
    for (final value in ['"$pngId"', 'W/"$pngId"', '"other", "$pngId"', '*']) {
      final response = await http.get(
        at('/memes/i/$pngId'),
        headers: {'if-none-match': value, 'range': 'bytes=0-1'},
      );
      expect(response.statusCode, 304, reason: value);
      expect(response.bodyBytes, isEmpty);
      expect(response.headers['etag'], '"$pngId"');
      expect(
        response.headers['cache-control'],
        'private, max-age=31536000, immutable',
      );
    }
    final other = await http.get(
      at('/memes/i/$pngId'),
      headers: {'if-none-match': '"${'f' * 64}"'},
    );
    expect(other.statusCode, 200);
    expect(other.bodyBytes, hasLength(11));
  });

  test('many pictures can be loaded without leaking file handles', () async {
    await serve(store);
    final responses = await Future.wait([
      for (var i = 0; i < 40; i++)
        http.get(
          at('/memes/i/$videoId'),
          headers: {'range': 'bytes=${i * 1000}-${i * 1000 + 99999}'},
        ),
    ]);
    for (final (i, response) in responses.indexed) {
      expect(response.statusCode, 206);
      expect(response.bodyBytes, video.sublist(i * 1000, i * 1000 + 100000));
    }
    // On Windows an open handle would keep the file from being replaced.
    await File('${store.path}/i/$videoId').delete();
    expect((await http.get(at('/memes/i/$videoId'))).statusCode, 404);
  });

  test('the content type is told from the first bytes', () {
    String sniff(List<int> bytes) =>
        sniffMemeContentType(Uint8List.fromList(bytes));
    expect(sniff([...png, 0, 0]), 'image/png');
    expect(sniff([0xFF, 0xD8, 0xFF, 0xE0, 0, 16]), 'image/jpeg');
    expect(sniff(ascii.encode('GIF89a....')), 'image/gif');
    expect(sniff(ascii.encode('GIF87a....')), 'image/gif');
    expect(sniff(ascii.encode('RIFF....WEBPVP8 ')), 'image/webp');
    expect(sniff([0, 0, 0, 32, ...ascii.encode('ftypmp42')]), 'video/mp4');
    expect(sniff(ascii.encode('RIFF....WAVEfmt ')), 'application/octet-stream');
    expect(sniff(ascii.encode('<html><script>')), 'application/octet-stream');
    expect(sniff(ascii.encode('GIF')), 'application/octet-stream');
    expect(sniff(const []), 'application/octet-stream');
  });
}
