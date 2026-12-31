/// The handshake `Noise_NNpsk0_25519_AESGCM_SHA256` of the Noise Protocol
/// Framework, revision 34 (https://noiseprotocol.org/noise.html), for rooms
/// on an internet server (#228).
///
/// Both sides know the key of the room (the "psk"). It keeps everything
/// secret even if X25519 falls one day; X25519 keeps old recordings secret if
/// the key of the room gets into the wrong hands later. Only what this one
/// pattern needs is here. Checked against published test vectors.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hashes;
import 'package:cryptography/cryptography.dart';

import 'streaming_aead.dart' show DamagedDataException;

const _publicKeyBytes = 32;
const _tagBytes = 16;
final _x25519 = X25519();
final _aes = AesGcm.with256bits();

List<int> _hmac(List<int> key, List<int> data) =>
    hashes.Hmac(hashes.sha256, key).convert(data).bytes;

/// The HKDF of Noise: [count] keys of 32 bytes.
List<List<int>> _hkdf(List<int> chainingKey, List<int> input, int count) {
  final temp = _hmac(chainingKey, input);
  final keys = <List<int>>[];
  for (var i = 1; i <= count; i++) {
    keys.add(_hmac(temp, [if (keys.isNotEmpty) ...keys.last, i]));
  }
  return keys;
}

/// AES-256-GCM with a counter as nonce. Each number is used once; a message
/// that is repeated, missing or out of order does not open.
final class NoiseCipher {
  /// A cipher for [key], starting at zero.
  NoiseCipher(List<int> key) : _key = SecretKey(key);

  final SecretKey _key;
  int _next = 0;

  /// Uses the nonce [number]; every number at most once per key to encrypt.
  static Uint8List nonce(int number) {
    // Two halves: browsers without WebAssembly have no 64 bit integers.
    final bytes = Uint8List(12);
    ByteData.sublistView(bytes)
      ..setUint32(4, number ~/ 0x100000000)
      ..setUint32(8, number % 0x100000000);
    return bytes;
  }

  /// Encrypts [clear]; the tag stands behind it.
  Future<Uint8List> seal(List<int> clear, {List<int> data = const []}) async {
    // Taken before the first wait: two calls never share a number.
    final number = _next++;
    final box = await _aes.encrypt(
      clear,
      secretKey: _key,
      nonce: nonce(number),
      aad: data,
    );
    return Uint8List(clear.length + _tagBytes)
      ..setAll(0, box.cipherText)
      ..setAll(clear.length, box.mac.bytes);
  }

  /// Opens the next message; throws a [DamagedDataException] when it is not
  /// exactly the one the other side sent next.
  Future<Uint8List> open(Uint8List sealed, {List<int> data = const []}) async {
    if (sealed.length < _tagBytes) throw const DamagedDataException();
    final number = _next++;
    final end = sealed.length - _tagBytes;
    try {
      final clear = await _aes.decrypt(
        SecretBox(
          Uint8List.sublistView(sealed, 0, end),
          nonce: nonce(number),
          mac: Mac(Uint8List.sublistView(sealed, end)),
        ),
        secretKey: _key,
        aad: data,
      );
      return Uint8List.fromList(clear);
    } on SecretBoxAuthenticationError {
      throw const DamagedDataException();
    }
  }
}

/// The two ciphers after a handshake.
typedef NoiseSession = ({NoiseCipher send, NoiseCipher receive});

/// The symmetric state of Noise.
final class _State {
  _State(List<int> prologue, List<int> psk) {
    // The name has exactly 32 bytes, so it is the first hash itself.
    _hash = utf8.encode('Noise_NNpsk0_25519_AESGCM_SHA256');
    _chain = _hash;
    _mixHash(prologue);
    if (psk.length != 32) throw ArgumentError('A room key has 32 bytes.');
    final [chain, hash, key] = _hkdf(_chain, psk, 3);
    _chain = chain;
    _mixHash(hash);
    _cipher = NoiseCipher(key);
  }

  late List<int> _hash;
  late List<int> _chain;
  late NoiseCipher _cipher;

  void _mixHash(List<int> data) =>
      _hash = hashes.sha256.convert([..._hash, ...data]).bytes;

  void mixKey(List<int> input) {
    final [chain, key] = _hkdf(_chain, input, 2);
    _chain = chain;
    _cipher = NoiseCipher(key);
  }

  /// A public key in the clear; with a psk it goes into the key as well.
  void mixPublicKey(List<int> key) {
    _mixHash(key);
    mixKey(key);
  }

  Future<Uint8List> seal(List<int> clear) async {
    final sealed = await _cipher.seal(clear, data: _hash);
    _mixHash(sealed);
    return sealed;
  }

  Future<Uint8List> open(Uint8List sealed) async {
    final clear = await _cipher.open(sealed, data: _hash);
    _mixHash(sealed);
    return clear;
  }

  /// First the cipher for messages of the guest, then the host's.
  (NoiseCipher, NoiseCipher) split() {
    final [guest, host] = _hkdf(_chain, const [], 2);
    return (NoiseCipher(guest), NoiseCipher(host));
  }
}

Future<List<int>> _shared(SimpleKeyPair own, List<int> other) async =>
    (await _x25519.sharedSecretKey(
      keyPair: own,
      remotePublicKey: SimplePublicKey(other, type: KeyPairType.x25519),
    )).extractBytes();

/// The guest's side of the handshake.
final class NoiseGuest {
  NoiseGuest._(this._state, this._ephemeral, this.hello);

  /// Starts with the key [psk] of the room. [prologue] is not sent; both
  /// sides must use the same. [ephemeral] is for test vectors only.
  static Future<NoiseGuest> start({
    required List<int> psk,
    required List<int> prologue,
    List<int> payload = const [],
    SimpleKeyPair? ephemeral,
  }) async {
    final state = _State(prologue, psk);
    final pair = ephemeral ?? await _x25519.newKeyPair();
    final public = (await pair.extractPublicKey()).bytes;
    state.mixPublicKey(public);
    final sealed = await state.seal(payload);
    return NoiseGuest._(
      state,
      pair,
      Uint8List.fromList([...public, ...sealed]),
    );
  }

  final _State _state;
  final SimpleKeyPair _ephemeral;

  /// The first message, for the host.
  final Uint8List hello;

  /// Reads the host's [answer]. Throws a [DamagedDataException] when it does
  /// not come from somebody with the key of the room.
  Future<({NoiseSession session, Uint8List payload})> finish(
    Uint8List answer,
  ) async {
    if (answer.length < _publicKeyBytes + _tagBytes) {
      throw const DamagedDataException();
    }
    final other = Uint8List.sublistView(answer, 0, _publicKeyBytes);
    _state.mixPublicKey(other);
    _state.mixKey(await _shared(_ephemeral, other));
    final payload = await _state.open(
      Uint8List.sublistView(answer, _publicKeyBytes),
    );
    final (guest, host) = _state.split();
    return (session: (send: guest, receive: host), payload: payload);
  }
}

/// Answers the guest's [hello] on the host with [payload]. Throws a
/// [DamagedDataException] when the guest does not know the key of the room.
Future<({NoiseSession session, Uint8List answer, Uint8List hello})>
answerNoiseGuest(
  Uint8List hello, {
  required List<int> psk,
  required List<int> prologue,
  List<int> payload = const [],
  SimpleKeyPair? ephemeral,
}) async {
  if (hello.length < _publicKeyBytes + _tagBytes) {
    throw const DamagedDataException();
  }
  final state = _State(prologue, psk);
  final other = Uint8List.sublistView(hello, 0, _publicKeyBytes);
  state.mixPublicKey(other);
  final greeting = await state.open(
    Uint8List.sublistView(hello, _publicKeyBytes),
  );
  final pair = ephemeral ?? await _x25519.newKeyPair();
  final public = (await pair.extractPublicKey()).bytes;
  state.mixPublicKey(public);
  state.mixKey(await _shared(pair, other));
  final sealed = await state.seal(payload);
  final (guest, host) = state.split();
  return (
    session: (send: host, receive: guest),
    answer: Uint8List.fromList([...public, ...sealed]),
    hello: greeting,
  );
}
