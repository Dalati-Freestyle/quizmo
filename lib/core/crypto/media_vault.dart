/// Encrypted media blocks for the server (#228, `docs/plans/encrypted-media-relay.md`).
///
/// A block says nothing about its content: its id is random, its size is
/// padded, and it does not know whether it holds a meme, a sound or a video.
/// The server only ever sees blocks and ids.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hashes;
import 'package:cryptography/cryptography.dart';
import 'package:equatable/equatable.dart';

import '../models/json.dart';
import 'streaming_aead.dart';

const _version = 'quizmo/file/1';
const _lengthBytes = 8;
const _blockCipher = StreamingAead();

String _encode(List<int> bytes) => base64UrlEncode(bytes).replaceAll('=', '');

/// 32 bytes as 43 characters.
final _token = RegExp(r'^[A-Za-z0-9_-]{43}$');

/// Whether [id] can be the id of a block.
bool isBlockId(String id) => _token.hasMatch(id);

/// What a device needs to load and open one block. Whoever has it can see
/// the medium, so it is handed out only when the device may (never earlier),
/// and never to the server.
final class BlockGrant extends Equatable {
  /// Creates the grant.
  const BlockGrant({
    required this.blockId,
    required this.key,
    required this.assetId,
    required this.mimeType,
  });

  /// Reads the grant out of a sealed message.
  factory BlockGrant.fromJson(JsonMap json) {
    final grant = BlockGrant(
      blockId: json.readString('block'),
      key: json.readString('key'),
      assetId: json.readString('asset'),
      mimeType: json.readString('mime'),
    );
    if (!isBlockId(grant.blockId) ||
        !_token.hasMatch(grant.key) ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(grant.assetId)) {
      throw const FormatException('Invalid block grant');
    }
    return grant;
  }

  /// Random id of the block on the server.
  final String blockId;

  /// Key of this one file.
  final String key;

  /// SHA-256 of the medium, checked after opening.
  final String assetId;

  /// MIME type of the medium.
  final String mimeType;

  /// The form for a sealed message.
  JsonMap toJson() => {
    'block': blockId,
    'key': key,
    'asset': assetId,
    'mime': mimeType,
  };

  /// Opens the [block] the server delivered. Throws a [DamagedDataException]
  /// unless it holds exactly the promised medium.
  Future<Uint8List> open(Uint8List block) async {
    final bytes = await openBlock(block, blockId: blockId, key: key);
    if (hashes.sha256.convert(bytes).toString() != assetId) {
      throw const DamagedDataException();
    }
    return bytes;
  }

  /// Opens a [block] without knowing its content beforehand.
  static Future<Uint8List> openBlock(
    Uint8List block, {
    required String blockId,
    required String key,
  }) async {
    final padded = await _blockCipher.open(
      block,
      key: base64Url.decode(base64Url.normalize(key)),
      context: utf8.encode('$_version/$blockId'),
    );
    if (padded.length < _lengthBytes) throw const DamagedDataException();
    // Two halves: browsers without WebAssembly have no 64 bit integers.
    final head = ByteData.sublistView(padded);
    final length = head.getUint32(0) * 0x100000000 + head.getUint32(4);
    if (length > padded.length - _lengthBytes) {
      throw const DamagedDataException();
    }
    return Uint8List.sublistView(padded, _lengthBytes, _lengthBytes + length);
  }

  // Never print the key.
  @override
  String toString() => 'BlockGrant(…)';

  @override
  List<Object?> get props => [blockId, key, assetId, mimeType];
}

/// Derives 32 bytes from a main key with HKDF-SHA256 for one purpose [info].
typedef DeriveKey = Future<List<int>> Function(String info);

/// [DeriveKey] for the main key [key] (32 bytes).
DeriveKey deriveFrom(List<int> key) {
  if (key.length != StreamingAead.keyBytes) {
    throw ArgumentError('A key has ${StreamingAead.keyBytes} bytes.');
  }
  final secret = Uint8List.fromList(key);
  return (info) async =>
      (await Hkdf(
            hmac: Hmac.sha256(),
            outputLength: StreamingAead.keyBytes,
          ).deriveKey(secretKey: SecretKey(secret), info: utf8.encode(info)))
          .extractBytes();
}

/// Encrypts media with one main key that never leaves the host: a random one
/// per room, or the key of the operator's library. Every file has a key of
/// its own, from which the main key cannot be found.
final class MediaVault {
  /// Uses the main key [key] (32 bytes).
  MediaVault(List<int> key) : _derive = deriveFrom(key);

  /// Uses a main key that only [_derive] knows.
  MediaVault.deriving(this._derive);

  /// A vault with a new random key, for one room.
  factory MediaVault.random() =>
      MediaVault(randomBytes(StreamingAead.keyBytes));

  final DeriveKey _derive;

  /// A random id for a new block.
  static String newBlockId() => _encode(randomBytes(32));

  /// The grant for the medium [assetId] in the block [blockId].
  Future<BlockGrant> grant({
    required String blockId,
    required String assetId,
    required String mimeType,
  }) async => BlockGrant(
    blockId: blockId,
    key: _encode(await _derive('$_version/$blockId')),
    assetId: assetId,
    mimeType: mimeType,
  );

  /// Encrypts [bytes] into a new block.
  Future<({BlockGrant grant, Uint8List block})> seal(
    Uint8List bytes, {
    required String mimeType,
  }) async {
    final grant = await this.grant(
      blockId: newBlockId(),
      assetId: hashes.sha256.convert(bytes).toString(),
      mimeType: mimeType,
    );
    return (grant: grant, block: await sealFor(grant, bytes));
  }

  /// Length of the block for a medium of [bytes] bytes.
  static int blockLength(int bytes) =>
      _blockCipher.sealedLength(paddedLength(_lengthBytes + bytes));

  /// Encrypts [bytes], the medium of [grant], into its block. Doing it again
  /// gives another block that the same grant opens.
  static Future<Uint8List> sealFor(BlockGrant grant, Uint8List bytes) {
    final padded = Uint8List(paddedLength(_lengthBytes + bytes.length));
    ByteData.sublistView(padded)
      ..setUint32(0, bytes.length ~/ 0x100000000)
      ..setUint32(4, bytes.length % 0x100000000);
    padded.setAll(_lengthBytes, bytes);
    return _blockCipher.seal(
      padded,
      key: base64Url.decode(base64Url.normalize(grant.key)),
      context: utf8.encode('$_version/${grant.blockId}'),
    );
  }

  @override
  String toString() => 'MediaVault(…)';
}

/// The Padmé length for [length] bytes (Nikitin et al., 2019): at most about
/// 12 % more, and so few different sizes that a known file is not recognised
/// by its exact length.
int paddedLength(int length) {
  if (length < 2) return length;
  final exponent = _log2(length);
  final keptBits = _log2(exponent) + 1;
  // Plain arithmetic: bit operations have only 32 bits in some browsers.
  var unit = 1;
  for (var i = 0; i < exponent - keptBits; i++) {
    unit *= 2;
  }
  return (length + unit - 1) ~/ unit * unit;
}

int _log2(int value) {
  var result = 0;
  for (var rest = value; rest >= 2; rest ~/= 2) {
    result++;
  }
  return result;
}
