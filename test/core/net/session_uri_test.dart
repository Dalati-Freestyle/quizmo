import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/net/session_uri.dart';

void main() {
  test('a typed host address may leave out http:// in the own network', () {
    for (final (input, expected) in [
      ('http://192.168.1.42:8080', 'http://192.168.1.42:8080'),
      (' 192.168.1.42:9000 ', 'http://192.168.1.42:9000'),
      ('192.168.1.42', 'http://192.168.1.42:8080'),
      ('tablet.local:8080', 'http://tablet.local:8080'),
      ('https://quiz.example.com/rooms/a', 'https://quiz.example.com/rooms/a'),
      ('quiz.example.com', null),
      ('ftp://192.168.1.42', null),
      ('http://user@192.168.1.42', null),
      ('', null),
    ]) {
      expect(parseHostAddress(input)?.toString(), expected, reason: input);
    }
  });

  test(
    'internet TV URL preserves HTTPS, port and room but removes view arguments',
    () {
      final launch = Uri.parse(
        'https://quiz.example.com:8443/rooms/secret/tv?theme=light#/tv',
      );
      expect(
        sessionUri(launch).toString(),
        'https://quiz.example.com:8443/rooms/secret',
      );
      expect(
        sessionSocketUri(launch).toString(),
        'wss://quiz.example.com:8443/rooms/secret/ws',
      );
    },
  );
  test('LAN spectator uses the same origin and root websocket', () {
    final launch = Uri.parse('http://192.168.1.2:8080/tv');
    expect(sessionUri(launch).toString(), 'http://192.168.1.2:8080');
    expect(sessionSocketUri(launch).toString(), 'ws://192.168.1.2:8080/ws');
    expect(isInternetSession(launch), isFalse);
  });
  test('the proxy access key survives on every session link', () {
    final launch = Uri.parse(
      'https://quiz.example.com/rooms/abc/tv?quizmo_key=k3y&session=s1&theme=dark',
    );
    expect(sessionUri(launch).queryParameters, {
      'session': 's1',
      kAccessKeyParameter: 'k3y',
    });
    expect(
      sessionSocketUri(launch).toString(),
      'wss://quiz.example.com/rooms/abc/ws?session=s1&quizmo_key=k3y',
    );
  });
}
