import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/crypto/noise_psk.dart';
import 'package:quizmo/core/crypto/streaming_aead.dart';

Uint8List hex(String text) => Uint8List.fromList([
  for (var i = 0; i < text.length; i += 2)
    int.parse(text.substring(i, i + 2), radix: 16),
]);

void main() {
  test('the published vectors of the pattern, both sides', () async {
    final vector = jsonDecode(
      File('test/fixtures/crypto/noise_nnpsk0.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final messages = [
      for (final m in vector['messages'] as List<dynamic>)
        (
          clear: hex((m as Map)['payload'] as String),
          sealed: hex(m['ciphertext'] as String),
        ),
    ];
    final psk = hex((vector['init_psks'] as List).single as String);
    final prologue = hex(vector['init_prologue'] as String);
    Future<SimpleKeyPair> pair(String name) =>
        X25519().newKeyPairFromSeed(hex(vector[name] as String));

    final guest = await NoiseGuest.start(
      psk: psk,
      prologue: prologue,
      payload: messages[0].clear,
      ephemeral: await pair('init_ephemeral'),
    );
    expect(guest.hello, messages[0].sealed);
    final host = await answerNoiseGuest(
      messages[0].sealed,
      psk: psk,
      prologue: prologue,
      payload: messages[1].clear,
      ephemeral: await pair('resp_ephemeral'),
    );
    expect(host.hello, messages[0].clear);
    expect(host.answer, messages[1].sealed);
    final done = await guest.finish(messages[1].sealed);
    expect(done.payload, messages[1].clear);
    for (var i = 2; i < messages.length; i++) {
      final (from, to) = i.isEven
          ? (done.session, host.session)
          : (host.session, done.session);
      expect(await from.send.seal(messages[i].clear), messages[i].sealed);
      expect(await to.receive.open(messages[i].sealed), messages[i].clear);
    }
  });

  test('another key or another room gets no answer', () async {
    final key = randomBytes(32);
    final guest = await NoiseGuest.start(psk: key, prologue: [1]);
    for (final (psk, prologue) in [
      (randomBytes(32), [1]),
      (key, [2]),
    ]) {
      await expectLater(
        answerNoiseGuest(guest.hello, psk: psk, prologue: prologue),
        throwsA(isA<DamagedDataException>()),
      );
    }
    final answer = (await answerNoiseGuest(
      guest.hello,
      psk: key,
      prologue: [1],
    )).answer;
    await expectLater(
      guest.finish(Uint8List.fromList([...answer]..last ^= 1)),
      throwsA(isA<DamagedDataException>()),
    );
  });
}
