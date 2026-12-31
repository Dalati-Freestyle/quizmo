import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/crypto/hpke_psk.dart';
import 'package:quizmo/core/crypto/streaming_aead.dart';

Uint8List hex(String text) => Uint8List.fromList([
  for (var i = 0; i < text.length; i += 2)
    int.parse(text.substring(i, i + 2), radix: 16),
]);

void main() {
  test('the vector of the standard, both directions', () async {
    final vector = jsonDecode(
      File('test/fixtures/crypto/hpke_psk.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    Uint8List of(String name) => hex(vector[name] as String);
    final sealed = Uint8List.fromList([...of('enc'), ...of('ct')]);
    expect(
      await hpkeSeal(
        of('pt'),
        recipient: of('pkRm'),
        psk: of('psk'),
        pskId: of('psk_id'),
        info: of('info'),
        data: of('aad'),
        ephemeral: await X25519().newKeyPairFromSeed(of('skEm')),
      ),
      sealed,
    );
    expect(
      await hpkeOpen(
        sealed,
        recipient: await X25519().newKeyPairFromSeed(of('skRm')),
        psk: of('psk'),
        pskId: of('psk_id'),
        info: of('info'),
        data: of('aad'),
      ),
      of('pt'),
    );
  });

  test('nothing but the right message, keys and purpose opens', () async {
    final pair = await X25519().newKeyPair();
    final other = await X25519().newKeyPair();
    final psk = randomBytes(32);
    final sealed = await hpkeSeal(
      [1, 2, 3],
      recipient: (await pair.extractPublicKey()).bytes,
      psk: psk,
      pskId: [1],
      info: [2],
    );
    Future<Uint8List> open(
      Uint8List message, {
      SimpleKeyPair? recipient,
      List<int>? key,
      List<int> pskId = const [1],
      List<int> info = const [2],
      List<int> data = const [],
    }) => hpkeOpen(
      message,
      recipient: recipient ?? pair,
      psk: key ?? psk,
      pskId: pskId,
      info: info,
      data: data,
    );
    expect(await open(sealed), [1, 2, 3]);
    final wrong = throwsA(isA<DamagedDataException>());
    for (var i = 0; i < sealed.length; i++) {
      // The highest bit of an X25519 key means nothing by its standard, but
      // here the key as it was sent goes into the secret.
      await expectLater(
        open(Uint8List.fromList(sealed)..[i] ^= 0x80),
        wrong,
        reason: 'byte $i',
      );
    }
    await expectLater(open(sealed, recipient: other), wrong);
    await expectLater(open(sealed, key: randomBytes(32)), wrong);
    await expectLater(open(sealed, pskId: [9]), wrong);
    await expectLater(open(sealed, info: [9]), wrong);
    await expectLater(open(sealed, data: [9]), wrong);
    await expectLater(open(Uint8List(47)), wrong);
    // A key that gives everybody the same secret.
    await expectLater(open(Uint8List(60)), wrong);
  });
}
