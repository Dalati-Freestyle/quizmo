import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/crypto/device_code.dart';
import 'package:quizmo/core/crypto/session_code.dart';
import 'package:quizmo/core/crypto/streaming_aead.dart';
import 'package:quizmo/core/net/device_unlock.dart';

void main() {
  final server = Uri.parse('https://quiz.example.com');

  test('a code survives its text, wrapped by a messenger too', () async {
    for (final inBrowser in [false, true]) {
      final code = (await DeviceUnlockRequest.create(
        server,
        inBrowser: inBrowser,
      )).code;
      expect(DeviceCode.tryParse(code.text), code);
      expect(DeviceCode.tryParse(code.text)!.inBrowser, inBrowser);
      expect(
        DeviceCode.tryParse(
          '${code.text.substring(0, 60)}\r\n ${code.text.substring(60)}\n',
        ),
        code,
      );
      expect('$code', isNot(contains(code.text.split('|')[4])));
    }
  });

  test('everything else is no code of a device', () async {
    final text = (await DeviceUnlockRequest.create(server)).code.text;
    final parts = text.split('|');
    String with_(int index, String value) =>
        ([...parts]..[index] = value).join('|');
    for (final wrong in [
      '',
      'https://quiz.example.com',
      RoomCode(server: server, room: 'a' * 32, key: randomBytes(32)).text,
      parts.sublist(0, 6).join('|'),
      '$text|more',
      with_(1, 'x'),
      with_(2, 'http://quiz.example.com'),
      with_(2, 'https://quiz.example.com/path'),
      with_(3, 'short'),
      with_(4, 'short'),
      with_(5, '../../api'),
      with_(6, 'tv'),
    ]) {
      expect(DeviceCode.tryParse(wrong), isNull, reason: wrong);
    }
    expect(
      () => DeviceCode.tryParse(with_(1, '2')),
      throwsA(isA<UnsupportedCodeException>()),
    );
    // Codes of rooms and TVs do not take it either.
    expect(SessionCode.tryParse(text), isNull);
  });

  test('the number changes with every part of the code', () async {
    final code = (await DeviceUnlockRequest.create(server)).code;
    expect(await code.checkNumber(), matches(r'^\d{3}( \d{3}){4}$'));
    DeviceCode other({
      Uri? at,
      List<int>? public,
      List<int>? key,
      String? id,
    }) => DeviceCode(
      server: at ?? code.server,
      publicKey: public == null ? code.publicKey : randomBytes(32),
      key: key == null ? code.key : randomBytes(32),
      device: id ?? code.device,
    );
    expect(await other().checkNumber(), await code.checkNumber());
    final numbers = {
      await code.checkNumber(),
      await other(at: Uri.parse('https://other.example.com')).checkNumber(),
      await other(public: const []).checkNumber(),
      await other(key: const []).checkNumber(),
      await other(id: 'A' * 22).checkNumber(),
      await DeviceCode(
        server: code.server,
        publicKey: code.publicKey,
        key: code.key,
        device: code.device,
        inBrowser: true,
      ).checkNumber(),
    };
    expect(numbers, hasLength(6));
  });

  test(
    'the number stays the same in every version and on every device',
    () async {
      // Worked out with Node's own PBKDF2; never change it, or devices with
      // different versions show different numbers.
      final code = DeviceCode(
        server: server,
        publicKey: Uint8List(32)..fillRange(0, 32, 1),
        key: Uint8List(32)..fillRange(0, 32, 2),
        device: 'A' * 22,
      );
      expect(await code.checkNumber(), '836 637 838 745 205');
    },
  );

  test('typed numbers are compared by their digits', () {
    expect(DeviceCode.digitsOf(' 12a3-45 6'), '123456');
    expect(DeviceCode.groupDigits(''), '');
    expect(DeviceCode.groupDigits('1234567'), '123 456 7');
  });
}
