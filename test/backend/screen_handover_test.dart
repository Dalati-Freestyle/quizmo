/// A TV gets the key of an encrypted room through the relay (#228), which
/// sees sealed bytes only and answers every unknown address the same way.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:quizmo/backend/internet_server.dart';
import 'package:quizmo/backend/web_client_bundle.dart';
import 'package:quizmo/core/crypto/session_code.dart';
import 'package:quizmo/core/crypto/streaming_aead.dart';
import 'package:quizmo/core/net/screen_handover.dart';
import 'package:web_socket_channel/io.dart';

void main() {
  late InternetServer server;
  late Uri base;
  late String room;

  setUp(() async {
    server = InternetServer(
      publicOrigin: Uri.parse('https://quiz.example.com'),
      webClient: InMemoryWebClientBundle({
        'index.html': Uint8List.fromList(utf8.encode('<html>quizmo</html>')),
      }),
    );
    base = Uri.parse('http://127.0.0.1:${await server.start(port: 0)}');
    final host = IOWebSocketChannel.connect(
      base.replace(scheme: 'ws', path: '/relay/host'),
      headers: {'Origin': 'https://quiz.example.com'},
    );
    final frame = await host.stream.first as String;
    room = (jsonDecode(frame) as Map<String, dynamic>)['room'] as String;
    addTearDown(() async {
      unawaited(host.sink.close());
      await server.close();
    });
  });

  ScreenCode newCode([String? other]) =>
      ScreenCode.random(server: base, room: other ?? room);

  test('the TV receives the key, a second message changes nothing', () async {
    final key = randomBytes(32);
    final code = newCode();
    final received = <Uint8List>[];
    final got = Completer<void>();
    final waiter = ScreenWaiter(
      code,
      onKey: (key) {
        received.add(key);
        if (!got.isCompleted) got.complete();
      },
    );
    addTearDown(waiter.close);
    // Junk from somebody who only knows the address is ignored.
    ScreenSendResult result;
    final forged = ScreenCode(
      server: code.server,
      room: code.room,
      key: randomBytes(32),
      screen: code.screen,
    );
    do {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      result = await sendKeyToScreen(forged, randomBytes(32));
    } while (result == ScreenSendResult.gone);
    expect(result, ScreenSendResult.sent);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(received, isEmpty);

    expect(await sendKeyToScreen(code, key), ScreenSendResult.sent);
    await got.future.timeout(const Duration(seconds: 5));
    expect(received, [key]);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(await sendKeyToScreen(code, key), ScreenSendResult.gone);
  });

  test('unknown rooms, TVs and addresses get the same answer', () async {
    final code = newCode();
    final elsewhere = newCode('AbCdEfGhIjKlMnOpQrStUvWxYz012345');
    final answers = [
      for (final path in [
        '/rooms/${code.room}/screen/${code.screen}',
        '/rooms/${elsewhere.room}/screen/${elsewhere.screen}',
        '/rooms/${code.room}/screen/short',
      ])
        await http.post(base.replace(path: path), body: 'QUJD'),
    ];
    expect({for (final a in answers) (a.statusCode, a.body)}, hasLength(1));
    expect(answers.first.statusCode, 404);
  });

  test('large messages are refused', () async {
    final code = newCode();
    final answer = await http.post(
      base.replace(path: '/rooms/${code.room}/screen/${code.screen}'),
      body: 'A' * 600,
    );
    expect(answer.statusCode, 413);
  });

  test('a sealed key opens only for its own TV', () async {
    final code = newCode();
    final sealed = await sealForScreen(code, randomBytes(32));
    final other = ScreenCode(
      server: code.server,
      room: code.room,
      key: code.key,
      screen: newCode().screen,
    );
    await expectLater(
      openForScreen(other, sealed),
      throwsA(isA<DamagedDataException>()),
    );
  });
}
