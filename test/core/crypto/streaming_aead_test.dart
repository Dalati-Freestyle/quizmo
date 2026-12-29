import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/crypto/streaming_aead.dart';

List<int> hex(String text) => [
  for (var i = 0; i < text.length; i += 2)
    int.parse(text.substring(i, i + 2), radix: 16),
];

Uint8List clear(int length) =>
    Uint8List.fromList([for (var i = 0; i < length; i++) i * 7 % 256]);

void main() {
  // The library itself: published vectors, so an update that breaks a
  // building block is noticed here.
  test('HKDF-SHA256 as in RFC 5869, test case 1', () async {
    final key = await Hkdf(hmac: Hmac.sha256(), outputLength: 42).deriveKey(
      secretKey: SecretKey(List.filled(22, 0x0b)),
      nonce: hex('000102030405060708090a0b0c'),
      info: hex('f0f1f2f3f4f5f6f7f8f9'),
    );
    expect(
      await key.extractBytes(),
      hex(
        '3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf'
        '34007208d5b887185865',
      ),
    );
  });

  test('AES-256-GCM as in the GCM specification, test case 14', () async {
    final box = await AesGcm.with256bits().encrypt(
      List.filled(16, 0),
      secretKey: SecretKey(List.filled(32, 0)),
      nonce: List.filled(12, 0),
    );
    expect(box.cipherText, hex('cea7403d4d606b6e074ec5d3baf39d18'));
    expect(box.mac.bytes, hex('d0d1c8a799996bf0265b98b5d48ab919'));
  });

  test('opens what Google Tink encrypted', () async {
    // Written by test/fixtures/crypto/tink_streaming.py.
    final file = jsonDecode(
      File('test/fixtures/crypto/tink_streaming.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final cases = file['cases'] as List<dynamic>;
    expect(cases, hasLength(7));
    for (final entry in cases.cast<Map<String, dynamic>>()) {
      final opened = await StreamingAead(segmentBytes: entry['segment'] as int)
          .open(
            base64Decode(entry['sealed'] as String),
            key: base64Decode(file['key'] as String),
            context: utf8.encode(file['context'] as String),
          );
      expect(opened, clear(entry['length'] as int));
    }
  });

  // With QUIZMO_TINK_OUT set, writes files for `tink_streaming.py check`.
  test('writes files for Tink', () async {
    final key = randomBytes(32);
    final cases = [
      for (final (segment, length) in [
        (256, 0),
        (256, 200),
        (256, 201),
        (256, 680),
        (65536, 300000),
      ])
        {
          'segment': segment,
          'length': length,
          'sealed': base64Encode(
            await StreamingAead(segmentBytes: segment)
                .seal(clear(length), key: key, context: utf8.encode('context')),
          ),
        },
    ];
    File(Platform.environment['QUIZMO_TINK_OUT']!).writeAsStringSync(
      jsonEncode({
        'key': base64Encode(key),
        'context': 'context',
        'cases': cases,
      }),
    );
  }, skip: Platform.environment['QUIZMO_TINK_OUT'] == null);

  group('refuses', () {
    const cipher = StreamingAead(segmentBytes: 80);
    final key = List.filled(32, 5);
    late Uint8List sealed;
    // 24 clear bytes in the first segment, 64 in each of the next ones.
    setUp(() async => sealed = await cipher.seal(clear(200), key: key));

    Future<void> refused(List<int> bytes) => expectLater(
      cipher.open(Uint8List.fromList(bytes), key: key),
      throwsA(isA<DamagedDataException>()),
    );

    test('every changed byte', () async {
      for (var i = 0; i < sealed.length; i++) {
        await refused([...sealed]..[i] ^= 1);
      }
    });

    test('every shorter file, also cut between two segments', () async {
      for (var length = 0; length < sealed.length; length++) {
        await refused(sealed.sublist(0, length));
      }
    });

    test('swapped, repeated and added segments', () async {
      final first = sealed.sublist(0, 80);
      final second = sealed.sublist(80, 160);
      final third = sealed.sublist(160, 240);
      final rest = sealed.sublist(240);
      await refused([...first, ...third, ...second, ...rest]);
      await refused([...first, ...second, ...second, ...rest]);
      await refused([...first, ...third, ...rest]);
      await refused([...sealed, 0]);
      await refused([...sealed, ...rest]);
    });

    test('segments of another file with the same key', () async {
      final other = await cipher.seal(clear(200), key: key);
      await refused([
        ...sealed.sublist(0, 80),
        ...other.sublist(80, 160),
        ...sealed.sublist(160),
      ]);
    });

    test('another key and another context', () async {
      await expectLater(
        cipher.open(sealed, key: List.filled(32, 6)),
        throwsA(isA<DamagedDataException>()),
      );
      await expectLater(
        cipher.open(sealed, key: key, context: [1]),
        throwsA(isA<DamagedDataException>()),
      );
    });
  });

  test('the same data never looks the same twice', () async {
    const cipher = StreamingAead();
    final key = randomBytes(32);
    final one = await cipher.seal(clear(50), key: key);
    final two = await cipher.seal(clear(50), key: key);
    expect(one.sublist(1, 40), isNot(two.sublist(1, 40)));
    expect(one.sublist(40), isNot(two.sublist(40)));
  });
}
