import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/crypto/session_code.dart';
import 'package:quizmo/core/crypto/streaming_aead.dart';

void main() {
  final server = Uri.parse('https://quiz.example.com');
  const room = 'AbCdEfGhIjKlMnOpQrStUvWxYz012345';
  final key = randomBytes(32);
  final code = RoomCode(server: server, room: room, key: key);

  test('both codes survive their text, also wrapped by a messenger', () {
    expect(SessionCode.tryParse(code.text), code);
    final screen = ScreenCode.random(
      server: Uri.parse('http://localhost:8080'),
      room: room,
    );
    expect(SessionCode.tryParse(screen.text), screen);
    final wrapped =
        ' ${screen.text.substring(0, 40)}\n'
        '${screen.text.substring(40)} ';
    expect(SessionCode.tryParse(wrapped), screen);
  });

  test('a code is no address that a camera would open', () {
    expect(Uri.parse('https://x').resolve('/').scheme, 'https');
    expect(code.text, startsWith('QUIZMO-ROOM|'));
    expect(
      RegExp(r'^[a-z][a-z0-9+.-]*:', caseSensitive: false).hasMatch(code.text),
      isFalse,
    );
  });

  test('everything else is no code', () {
    for (final text in [
      '',
      'https://quiz.example.com/rooms/$room',
      'WIFI:T:WPA;S:home;P:secret;;',
      '${code.text}|more',
      code.text.replaceFirst('https:', 'http:'),
      code.text.replaceFirst('quiz.', 'user@quiz.'),
      code.text.replaceFirst('.com', '.com/path'),
      code.text.replaceFirst(room, '../$room'),
      code.text.substring(0, code.text.length - 1),
      code.text.replaceFirst('|1|', '|0|'),
      code.text.replaceFirst('ROOM', 'TV'),
    ]) {
      expect(SessionCode.tryParse(text), isNull, reason: text);
    }
  });

  test('a newer code asks for an update', () {
    expect(
      () => SessionCode.tryParse(code.text.replaceFirst('|1|', '|3|')),
      throwsA(isA<UnsupportedCodeException>()),
    );
    final screen = ScreenCode.random(server: server, room: room);
    expect(
      () => SessionCode.tryParse(screen.text.replaceFirst('|1|', '|2|')),
      throwsA(isA<UnsupportedCodeException>()),
    );
  });

  test('the code of a server with a password carries its access key', () {
    final access = 'Zugang-_${'x' * 24}';
    final guarded = RoomCode(
      server: server,
      room: room,
      key: key,
      access: access,
    );
    expect(guarded, isNot(code));
    expect(guarded.text, startsWith('QUIZMO-ROOM|2|'));
    expect(SessionCode.tryParse(guarded.text), guarded);
    expect('$guarded', 'RoomCode(…)');
    // Without one the code stays what older versions read.
    expect(code.text, startsWith('QUIZMO-ROOM|1|'));
    for (final text in [
      code.text.replaceFirst('|1|', '|2|'),
      '${code.text}|$access',
      guarded.text.replaceFirst(access, 'short'),
      guarded.text.replaceFirst(access, '$access&sealed=0'),
    ]) {
      expect(SessionCode.tryParse(text), isNull, reason: text);
    }
  });

  test('the number of a TV depends on its room, address and key', () {
    final screen = ScreenCode.random(server: server, room: room);
    ScreenCode other({String? room, String? screenId}) => ScreenCode(
      server: server,
      room: room ?? screen.room,
      key: screen.key,
      screen: screenId ?? screen.screen,
    );
    expect(screen.checkNumber, matches(r'^\d{3} \d{3}$'));
    expect(other().checkNumber, screen.checkNumber);
    expect(other(room: 'x' * 32).checkNumber, isNot(screen.checkNumber));
    expect(other(screenId: 'y' * 22).checkNumber, isNot(screen.checkNumber));
  });

  test('keys never show up when a code is printed', () {
    expect('$code', 'RoomCode(…)');
  });
}
