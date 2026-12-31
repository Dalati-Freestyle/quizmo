/// Address, sign-in and readiness of an own server (#229).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quizmo/core/net/app_sign_in.dart';
import 'package:quizmo/core/net/relay_access.dart';

void main() {
  final origin = Uri.parse('https://quiz.example.com');

  test('an address is HTTPS; plain HTTP only on this device', () {
    expect(parseRelayOrigin('quiz.example.com'), origin);
    expect(parseRelayOrigin(' https://quiz.example.com/rooms/x?a=b '), origin);
    expect(
      parseRelayOrigin('http://localhost:8080'),
      Uri.parse('http://localhost:8080'),
    );
    for (final bad in [
      '',
      'http://quiz.example.com',
      'http://192.168.1.5:8080',
      'https://user:secret@quiz.example.com',
      'ftp://quiz.example.com',
      'https://',
    ]) {
      expect(parseRelayOrigin(bad), isNull, reason: bad);
    }
  });

  test('a sign-in is sent to its own server only and never printed', () {
    addTearDown(() => RelaySignIns.use(null));
    const signIn = SessionSignIn('_oauth2_proxy=secret');
    RelaySignIns.use(RelayAccess(origin: origin, signIn: signIn));
    for (final uri in [
      'https://quiz.example.com/rooms/a',
      'wss://quiz.example.com/rooms/a/ws',
    ]) {
      expect(RelaySignIns.headersFor(Uri.parse(uri)), signIn.headers);
    }
    for (final uri in [
      'https://evil.example/rooms/a',
      'http://quiz.example.com/rooms/a',
      'https://quiz.example.com:8443/rooms/a',
      'http://192.168.1.5:8080',
    ]) {
      expect(RelaySignIns.headersFor(Uri.parse(uri)), isEmpty, reason: uri);
    }
    const password = PasswordSignIn(user: 'ada', password: 'secret');
    expect('$signIn $password', isNot(contains('secret')));
    for (final stored in [signIn, password]) {
      expect(RelaySignIn.fromJson(stored.toJson())!.headers, stored.headers);
    }
    expect(RelaySignIn.fromJson(null), isNull);
    expect(RelaySignIn.fromJson({'cookie': ''}), isNull);
  });

  Future<RelayProbe> probe(
    Map<String, http.Response> answers, {
    void Function(http.BaseRequest)? onRequest,
  }) => probeRelay(
    RelayAccess(origin: origin),
    client: MockClient((request) async {
      onRequest?.call(request);
      return answers[request.url.path] ?? http.Response('', 404);
    }),
  );

  test('the probe tells every kind of server apart', () async {
    final open = http.Response('{"service":"quizmo-relay","apps":1}', 200);
    expect(
      await probe({
        '/api/health': open,
        '/relay/app': open,
      }, onRequest: (request) => expect(request.followRedirects, isFalse)),
      RelayProbe.ready,
    );
    expect(
      await probe({
        '/api/health': open,
        '/relay/app': http.Response(
          '',
          302,
          headers: {'location': 'https://a'},
        ),
      }),
      RelayProbe.signInNeeded,
    );
    expect(
      await probe({
        '/api/health': open,
        // A sign-in page answered with 200 is no permission.
        '/relay/app': http.Response('<html>Sign in</html>', 200),
      }),
      RelayProbe.signInNeeded,
    );
    expect(
      await probe({
        '/api/health': http.Response(
          '',
          401,
          headers: {'www-authenticate': 'Basic realm="restricted"'},
        ),
      }),
      RelayProbe.passwordNeeded,
    );
    expect(
      await probe({
        '/api/health': http.Response('{"service":"quizmo-relay"}', 200),
      }),
      RelayProbe.tooOld,
    );
    expect(
      await probe({'/api/health': http.Response('{"status":"ok"}', 200)}),
      RelayProbe.notQuizmo,
    );
    expect(
      await probe({'/api/health': http.Response('', 502)}),
      RelayProbe.unreachable,
    );
    expect(
      await probeRelay(
        RelayAccess(origin: origin),
        client: MockClient((_) async => throw http.ClientException('offline')),
      ),
      RelayProbe.unreachable,
    );
  });

  test('only the app that asked can open the session', () async {
    const cookie = '_oauth2_proxy=abc|123; _oauth2_proxy_1=def';
    final request = await AppSignInRequest.create(origin);
    final other = await AppSignInRequest.create(origin);
    final data = await sealSession(
      cookie,
      appKey: request.appKey,
      origin: origin,
    );
    expect(isAppKey(request.appKey), isTrue);
    expect(data, isNot(contains('abc')));
    expect((await request.open(data)).cookie, cookie);
    expect(request.code, await signInCode(request.appKey));
    expect(request.code, matches(RegExp(r'^\d{3} \d{3}$')));

    await expectLater(other.open(data), throwsFormatException);
    final swapped = data[50] == 'A' ? 'B' : 'A';
    await expectLater(
      request.open(data.replaceRange(50, 51, swapped)),
      throwsFormatException,
    );
    await expectLater(
      request.open(data.substring(0, data.length - 4)),
      throwsFormatException,
    );
    await expectLater(request.open('x'), throwsFormatException);
    // Sealed for another server.
    await expectLater(
      request.open(
        await sealSession(
          cookie,
          appKey: request.appKey,
          origin: Uri.parse('https://evil.example'),
        ),
      ),
      throwsFormatException,
    );
  });
}
