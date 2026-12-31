/// One device unlocks another for the fixed meme sets over the relay (#228).
/// The relay sees sealed bytes only, and only the device that made the code
/// can open them.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quizmo/backend/internet_server.dart';
import 'package:quizmo/backend/web_client_bundle.dart';
import 'package:quizmo/core/crypto/library_key.dart';
import 'package:quizmo/core/crypto/streaming_aead.dart';
import 'package:quizmo/core/net/device_unlock.dart';
import 'package:quizmo/core/net/relay_access.dart';
import 'package:quizmo/core/net/sealed_waiter.dart';

void main() {
  final key = LibraryKey.random();
  late InternetServer server;
  late int port;
  late RelayAccess access;

  Future<InternetServer> start(int at) async {
    final server = InternetServer(
      publicOrigin: Uri.parse('http://localhost:$at'),
      webClient: InMemoryWebClientBundle({
        'index.html': Uint8List.fromList(utf8.encode('<html>quizmo</html>')),
      }),
    );
    port = await server.start(port: at);
    return server;
  }

  setUp(() async {
    // The origin has to be known before the server starts.
    final free = await ServerSocket.bind('127.0.0.1', 0);
    final at = free.port;
    await free.close();
    server = await start(at);
    access = RelayAccess(origin: Uri.parse('http://localhost:$port'));
    addTearDown(() => server.close());
  });

  Future<(SealedWaiter<LibraryKey>, List<LibraryKey>)> waiting(
    DeviceUnlockRequest request, {
    Future<bool> Function(LibraryKey key)? accepts,
  }) async {
    final received = <LibraryKey>[];
    final ready = Completer<void>();
    final waiter = request.wait(
      access: access,
      onKey: received.add,
      accepts: accepts,
      onWaiting: (waiting) {
        if (waiting && !ready.isCompleted) ready.complete();
      },
    );
    addTearDown(waiter.close);
    await ready.future.timeout(const Duration(seconds: 5));
    // The relay notes the device right after the answer to its upgrade.
    await Future<void>.delayed(const Duration(milliseconds: 100));
    return (waiter, received);
  }

  test('the waiting device gets the key, once', () async {
    final request = await DeviceUnlockRequest.create(access.origin);
    expect(
      await sendLibraryKey(request.code, key, access: access),
      DeviceUnlockResult.gone,
    );
    final (_, received) = await waiting(request);
    expect(
      await sendLibraryKey(request.code, key, access: access),
      DeviceUnlockResult.sent,
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(received, [key]);
    expect(
      await sendLibraryKey(request.code, key, access: access),
      DeviceUnlockResult.gone,
    );
  });

  test('somebody who saw the code cannot open it, junk is ignored', () async {
    final request = await DeviceUnlockRequest.create(access.origin);
    final sealed = await sealForDevice(request.code, key);
    // They know the whole code, but have to make a key pair of their own.
    final spy = await DeviceUnlockRequest.create(access.origin);
    await expectLater(spy.open(sealed), throwsA(isA<DamagedDataException>()));
    expect(await request.open(sealed), key);

    // What is no library key is ignored, the device keeps waiting.
    final (_, received) = await waiting(request);
    final address = access.origin.resolve(
      '/relay/unlock/${request.code.device}',
    );
    final junk = await http.post(address, body: base64Encode(randomBytes(120)));
    expect(junk.statusCode, 200);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(received, isEmpty);
    await sendLibraryKey(request.code, key, access: access);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(received, [key]);
  });

  test(
    'a key that does not fit is ignored, the right one still counts',
    () async {
      final request = await DeviceUnlockRequest.create(access.origin);
      final (_, received) = await waiting(
        request,
        accepts: (candidate) async => candidate == key,
      );
      // Whoever saw the code can seal a key of their own.
      expect(
        await sendLibraryKey(request.code, LibraryKey.random(), access: access),
        DeviceUnlockResult.sent,
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(received, isEmpty);
      await sendLibraryKey(request.code, key, access: access);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(received, [key]);
    },
  );

  test('a flood of unlock requests has a limit of its own', () async {
    final device = (await DeviceUnlockRequest.create(access.origin))
        .code
        .device;
    final client = http.Client();
    addTearDown(client.close);
    Future<int> post(String id) async => (await client.post(
      access.origin.resolve('/relay/unlock/$id'),
      body: 'QUJD',
    )).statusCode;
    // Addresses that cannot exist do not count.
    for (var i = 0; i < 5; i++) {
      expect(await post('short'), 404);
    }
    for (var i = 0; i < InternetServer.unlocksPerMinute; i++) {
      expect(await post(device), 404);
    }
    expect(await post(device), 429);
    expect(await post('short'), 404);
  });

  test('neither key nor code is in what the relay carries', () async {
    final request = await DeviceUnlockRequest.create(access.origin);
    http.Request? seen;
    await sendLibraryKey(
      request.code,
      key,
      access: access,
      client: MockClient((sent) async {
        seen = sent;
        return http.Response('{}', 200);
      }),
    );
    final all =
        '${seen!.url}${seen!.headers}${seen!.body}'
        '${latin1.decode(base64Decode(seen!.body))}';
    expect(all, contains(request.code.device));
    for (final secret in [
      key.text.split('|').last,
      latin1.decode(key.bytes),
      base64Encode(request.code.key),
      latin1.decode(request.code.key),
    ]) {
      expect(all.contains(secret), isFalse);
    }
  });

  test('unknown devices and odd addresses get the same answer', () async {
    final code = (await DeviceUnlockRequest.create(access.origin)).code;
    final answers = [
      for (final path in [
        '/relay/unlock/${code.device}',
        '/relay/unlock/short',
        '/relay/unlock/..%2F..%2Fapi%2Fhealth%2Fx',
      ])
        await http.post(access.origin.resolve(path), body: 'QUJD'),
    ];
    expect({for (final a in answers) (a.statusCode, a.body)}, hasLength(1));
    expect(answers.first.statusCode, 404);
    final large = await http.post(
      access.origin.resolve('/relay/unlock/${code.device}'),
      body: 'A' * 600,
    );
    expect(large.statusCode, 413);
  });

  test('the device comes back after a restart of the server', () async {
    final request = await DeviceUnlockRequest.create(access.origin);
    final (_, received) = await waiting(request);
    await server.close();
    server = await start(port);
    var result = DeviceUnlockResult.gone;
    for (var i = 0; i < 100 && result != DeviceUnlockResult.sent; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      result = await sendLibraryKey(request.code, key, access: access);
    }
    expect(result, DeviceUnlockResult.sent);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(received, [key]);
  });

  test('a sign-in in front of the server is named, never followed', () async {
    final code = (await DeviceUnlockRequest.create(access.origin)).code;
    Future<DeviceUnlockResult> answer(http.Response response) => sendLibraryKey(
      code,
      key,
      access: access,
      client: MockClient((request) async {
        expect(request.followRedirects, isFalse);
        return response;
      }),
    );
    expect(
      await answer(
        http.Response('', 302, headers: {'location': 'https://a.b'}),
      ),
      DeviceUnlockResult.signInNeeded,
    );
    expect(
      await answer(http.Response('<html>sign in</html>', 200)),
      DeviceUnlockResult.signInNeeded,
    );
    expect(await answer(http.Response('', 502)), DeviceUnlockResult.failed);
    expect(
      () => sendLibraryKey(
        code,
        key,
        access: RelayAccess(origin: Uri.parse('https://other.example.com')),
      ),
      throwsArgumentError,
    );
  });
}
