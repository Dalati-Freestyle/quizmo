/// AES-GCM-HKDF streaming encryption as Google Tink defines it (#228):
/// https://developers.google.com/tink/streaming-aead/aes_gcm_hkdf_streaming
///
/// The data is cut into segments that are checked one by one, so a changed,
/// swapped, repeated or missing segment is noticed. Only the 256 bit variant
/// with SHA-256 exists here. The format is not ours: never change it, files
/// written by Tink must stay readable (`test/core/crypto/`).
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Encrypted data that was changed, cut off, or made for another key or
/// another place. Nothing of it may be shown.
final class DamagedDataException implements Exception {
  /// Creates the exception.
  const DamagedDataException();

  @override
  String toString() => 'DamagedDataException';
}

/// [length] bytes from the random generator of the operating system.
Uint8List randomBytes(int length) {
  final random = Random.secure();
  return Uint8List.fromList([
    for (var i = 0; i < length; i++) random.nextInt(256),
  ]);
}

/// Encrypts and decrypts whole files in segments.
final class StreamingAead {
  /// Creates the cipher; [segmentBytes] is the size of an encrypted segment.
  const StreamingAead({this.segmentBytes = 64 * 1024})
    : assert(segmentBytes > headerBytes + tagBytes);

  /// Size of one encrypted segment, tag included.
  final int segmentBytes;

  /// Bytes of a key.
  static const keyBytes = 32;

  /// Bytes in front of the first segment: length, salt and nonce prefix.
  static const headerBytes = 1 + _saltBytes + _prefixBytes;

  /// Bytes of the tag behind every segment.
  static const tagBytes = 16;

  static const _saltBytes = 32;
  static const _prefixBytes = 7;
  static const _maxSegments = 0x100000000;

  int get _firstClear => segmentBytes - headerBytes - tagBytes;
  int get _nextClear => segmentBytes - tagBytes;

  Future<SecretKey> _segmentKey(
    List<int> key,
    List<int> salt,
    List<int> context,
  ) => Hkdf(
    hmac: Hmac.sha256(),
    outputLength: keyBytes,
  ).deriveKey(secretKey: SecretKey(key), nonce: salt, info: context);

  static Uint8List _nonce(List<int> prefix, int segment, {required bool last}) {
    final nonce = Uint8List(12)..setAll(0, prefix);
    ByteData.sublistView(nonce).setUint32(_prefixBytes, segment);
    nonce[11] = last ? 1 : 0;
    return nonce;
  }

  static void _checkKey(List<int> key) {
    if (key.length != keyBytes) {
      throw ArgumentError('A key has $keyBytes bytes.');
    }
  }

  /// Length of [clearBytes] bytes once they are encrypted.
  int sealedLength(int clearBytes) {
    final rest = clearBytes - _firstClear;
    final segments = rest <= 0 ? 1 : 1 + (rest + _nextClear - 1) ~/ _nextClear;
    return headerBytes + clearBytes + segments * tagBytes;
  }

  /// Encrypts [clear] with [key]. [context] is not stored; the same bytes
  /// are needed to decrypt.
  Future<Uint8List> seal(
    Uint8List clear, {
    required List<int> key,
    List<int> context = const [],
  }) async {
    _checkKey(key);
    final cipher = AesGcm.with256bits();
    final salt = randomBytes(_saltBytes);
    final prefix = randomBytes(_prefixBytes);
    final segmentKey = await _segmentKey(key, salt, context);
    final out = BytesBuilder(copy: false)
      ..addByte(headerBytes)
      ..add(salt)
      ..add(prefix);
    var start = 0;
    for (var segment = 0; ; segment++) {
      if (segment >= _maxSegments) throw ArgumentError('Too much data.');
      final end = start + (segment == 0 ? _firstClear : _nextClear);
      final last = end >= clear.length;
      final box = await cipher.encrypt(
        Uint8List.sublistView(clear, start, last ? clear.length : end),
        secretKey: segmentKey,
        nonce: _nonce(prefix, segment, last: last),
      );
      out
        ..add(box.cipherText)
        ..add(box.mac.bytes);
      if (last) return out.takeBytes();
      start = end;
    }
  }

  /// Decrypts [sealed]; throws a [DamagedDataException] when a single bit is
  /// not as it was, or [key] or [context] are others.
  Future<Uint8List> open(
    Uint8List sealed, {
    required List<int> key,
    List<int> context = const [],
  }) async {
    _checkKey(key);
    if (sealed.length < headerBytes + tagBytes || sealed[0] != headerBytes) {
      throw const DamagedDataException();
    }
    final cipher = AesGcm.with256bits();
    final salt = Uint8List.sublistView(sealed, 1, 1 + _saltBytes);
    final prefix = Uint8List.sublistView(sealed, 1 + _saltBytes, headerBytes);
    final segmentKey = await _segmentKey(key, salt, context);
    final out = BytesBuilder(copy: false);
    var start = headerBytes;
    for (var segment = 0; ; segment++) {
      final full = (segment + 1) * segmentBytes;
      final last = full >= sealed.length;
      final end = last ? sealed.length : full;
      if (end - start < tagBytes) throw const DamagedDataException();
      try {
        out.add(
          await cipher.decrypt(
            SecretBox(
              Uint8List.sublistView(sealed, start, end - tagBytes),
              nonce: _nonce(prefix, segment, last: last),
              mac: Mac(Uint8List.sublistView(sealed, end - tagBytes, end)),
            ),
            secretKey: segmentKey,
          ),
        );
      } on SecretBoxAuthenticationError {
        throw const DamagedDataException();
      }
      if (last) return out.takeBytes();
      start = end;
    }
  }
}
