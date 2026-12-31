/// Hybrid Public Key Encryption (RFC 9180) in its mode with a pre-shared key,
/// for one message: DHKEM(X25519, HKDF-SHA256), HKDF-SHA256, AES-256-GCM
/// (#228).
///
/// Only the holder of the private key opens the message. The pre-shared key
/// keeps it secret from somebody who recorded it and breaks X25519 one day.
/// Checked against the vectors of the standard, never change it.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hashes;
import 'package:cryptography/cryptography.dart';

import 'streaming_aead.dart' show DamagedDataException;

const _publicKeyBytes = 32;
const _tagBytes = 16;
const _modePsk = 1;
final _x25519 = X25519();
final _aes = AesGcm.with256bits();

// KEM 0x0020, KDF 0x0001, AEAD 0x0002.
final _kemSuite = [...utf8.encode('KEM'), 0x00, 0x20];
final _suite = [...utf8.encode('HPKE'), 0x00, 0x20, 0x00, 0x01, 0x00, 0x02];

List<int> _hmac(List<int> key, List<int> data) =>
    hashes.Hmac(hashes.sha256, key).convert(data).bytes;

/// `LabeledExtract` of the standard.
List<int> _extract(
  List<int> suite,
  List<int> salt,
  String label,
  List<int> input,
) => _hmac(salt, [
  ...utf8.encode('HPKE-v1'),
  ...suite,
  ...utf8.encode(label),
  ...input,
]);

/// `LabeledExpand` of the standard, for at most one block of SHA-256.
List<int> _expand(
  List<int> suite,
  List<int> key,
  String label,
  List<int> info,
  int length,
) => _hmac(key, [
  0,
  length,
  ...utf8.encode('HPKE-v1'),
  ...suite,
  ...utf8.encode(label),
  ...info,
  1,
]).sublist(0, length);

/// The shared secret of the key encapsulation.
Future<List<int>> _shared(
  SimpleKeyPair own,
  List<int> other, {
  required List<int> encapsulated,
  required List<int> recipient,
}) async {
  final secret = await (await _x25519.sharedSecretKey(
    keyPair: own,
    remotePublicKey: SimplePublicKey(other, type: KeyPairType.x25519),
  )).extractBytes();
  // The standard demands this check: some points give a known secret.
  if (secret.every((byte) => byte == 0)) throw const DamagedDataException();
  return _expand(
    _kemSuite,
    _extract(_kemSuite, const [], 'eae_prk', secret),
    'shared_secret',
    [...encapsulated, ...recipient],
    32,
  );
}

({SecretKey key, List<int> nonce}) _schedule(
  List<int> shared, {
  required List<int> psk,
  required List<int> pskId,
  required List<int> info,
}) {
  if (psk.length < 32 || pskId.isEmpty) {
    throw ArgumentError('A pre-shared key has at least 32 bytes and a name.');
  }
  final context = [
    _modePsk,
    ..._extract(_suite, const [], 'psk_id_hash', pskId),
    ..._extract(_suite, const [], 'info_hash', info),
  ];
  final secret = _extract(_suite, shared, 'secret', psk);
  return (
    key: SecretKey(_expand(_suite, secret, 'key', context, 32)),
    nonce: _expand(_suite, secret, 'base_nonce', context, 12),
  );
}

/// [clear], sealed for the holder of the private key to [recipient]: the
/// encapsulated key followed by the ciphertext. [ephemeral] is for test
/// vectors only.
Future<Uint8List> hpkeSeal(
  List<int> clear, {
  required List<int> recipient,
  required List<int> psk,
  required List<int> pskId,
  required List<int> info,
  List<int> data = const [],
  SimpleKeyPair? ephemeral,
}) async {
  final pair = ephemeral ?? await _x25519.newKeyPair();
  final encapsulated = (await pair.extractPublicKey()).bytes;
  final (:key, :nonce) = _schedule(
    await _shared(
      pair,
      recipient,
      encapsulated: encapsulated,
      recipient: recipient,
    ),
    psk: psk,
    pskId: pskId,
    info: info,
  );
  final box = await _aes.encrypt(
    clear,
    secretKey: key,
    nonce: nonce,
    aad: data,
  );
  return Uint8List.fromList([
    ...encapsulated,
    ...box.cipherText,
    ...box.mac.bytes,
  ]);
}

/// Opens what [hpkeSeal] made for [recipient]; throws a
/// [DamagedDataException] for anything else.
Future<Uint8List> hpkeOpen(
  Uint8List sealed, {
  required SimpleKeyPair recipient,
  required List<int> psk,
  required List<int> pskId,
  required List<int> info,
  List<int> data = const [],
}) async {
  if (sealed.length < _publicKeyBytes + _tagBytes) {
    throw const DamagedDataException();
  }
  final encapsulated = Uint8List.sublistView(sealed, 0, _publicKeyBytes);
  final end = sealed.length - _tagBytes;
  final (:key, :nonce) = _schedule(
    await _shared(
      recipient,
      encapsulated,
      encapsulated: encapsulated,
      recipient: (await recipient.extractPublicKey()).bytes,
    ),
    psk: psk,
    pskId: pskId,
    info: info,
  );
  try {
    return Uint8List.fromList(
      await _aes.decrypt(
        SecretBox(
          Uint8List.sublistView(sealed, _publicKeyBytes, end),
          nonce: nonce,
          mac: Mac(Uint8List.sublistView(sealed, end)),
        ),
        secretKey: key,
        aad: data,
      ),
    );
  } on SecretBoxAuthenticationError {
    throw const DamagedDataException();
  }
}
