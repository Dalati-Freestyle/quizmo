/// The key of the fixed meme sets on a server (#228): the operator creates it
/// with `tool/import_meme_store.dart` and unlocks the devices that host.
///
/// Only the files named in `test/core/library_key_users_test.dart` may use it.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hashes;

import 'media_vault.dart';
import 'session_code.dart' show UnsupportedCodeException;
import 'streaming_aead.dart';

/// 32 secret bytes from which every address and every key of the library
/// follows. Nobody without them finds, recognises or opens a block.
final class LibraryKey {
  /// Uses [bytes] as the key.
  LibraryKey(List<int> bytes)
    : _text = [_kind, _version, _encode(bytes)].join('|'),
      _derive = deriveFrom(bytes),
      _name = _encode(bytes);

  /// A key whose bytes nobody can read, only [derive] uses them (browsers
  /// keep it that way). [name] tells two of them apart.
  LibraryKey.unreadable(DeriveKey derive, {required String name})
    : _text = null,
      _derive = derive,
      _name = 'unreadable|$name';

  /// A new key.
  factory LibraryKey.random() =>
      LibraryKey(randomBytes(StreamingAead.keyBytes));

  /// Reads the content of a key file or its QR code; `null` when it is none.
  ///
  /// Throws an [UnsupportedCodeException] for a key of a newer version.
  static LibraryKey? tryParse(String text) {
    // Editors add marks and line ends, messengers wrap.
    final parts = text.replaceAll(RegExp(r'[\s\uFEFF]'), '').split('|');
    if (parts.length < 2 || parts[0] != _kind) return null;
    if (parts[1] != _version) {
      if (int.tryParse(parts[1]) case final int version when version > 1) {
        throw const UnsupportedCodeException();
      }
      return null;
    }
    if (parts.length != 3 || !isBlockId(parts[2])) return null;
    try {
      return LibraryKey(base64Url.decode(base64Url.normalize(parts[2])));
    } on FormatException {
      return null;
    }
  }

  static const _kind = 'QUIZMO-LIBRARY';
  static const _version = '1';

  final String? _text;
  final DeriveKey _derive;
  final String _name;

  /// The secret bytes; only when [readable].
  Uint8List get bytes =>
      base64Url.decode(base64Url.normalize(text.split('|').last));

  /// Whether this device can read the key itself and so pass it on.
  bool get readable => _text != null;

  /// Content of the key file and of the QR code; only when [readable].
  String get text =>
      _text ?? (throw StateError('This key cannot be read here.'));

  static String _encode(List<int> bytes) =>
      base64UrlEncode(bytes).replaceAll('=', '');

  Future<String> _block(String name) async =>
      _encode(await _derive('quizmo/library/1/$name'));

  /// Address of the list of sets.
  Future<String> catalogBlock() => _block('catalog');

  /// Address of the set file whose content has the SHA-256 [hash].
  Future<String> setBlock(String hash) => _block('set/$hash');

  /// The grant for the picture, video or poster [assetId]. It opens this one
  /// file only, so guests may get it.
  Future<BlockGrant> grantFor(String assetId, String mimeType) async =>
      MediaVault.deriving(_derive).grant(
        blockId: await _block('asset/$assetId'),
        assetId: assetId,
        mimeType: mimeType,
      );

  /// Encrypts [bytes] for the address [blockId].
  Future<Uint8List> seal(String blockId, Uint8List bytes) async =>
      MediaVault.sealFor(await _grant(blockId, bytes), bytes);

  Future<BlockGrant> _grant(String blockId, Uint8List bytes) =>
      MediaVault.deriving(_derive).grant(
        blockId: blockId,
        assetId: hashes.sha256.convert(bytes).toString(),
        mimeType: '',
      );

  /// Opens the [block] from the address [blockId]; throws a
  /// [DamagedDataException] when it was changed or belongs elsewhere.
  Future<Uint8List> open(String blockId, Uint8List block) async =>
      BlockGrant.openBlock(
        block,
        blockId: blockId,
        key: (await _grant(blockId, Uint8List(0))).key,
      );

  @override
  bool operator ==(Object other) => other is LibraryKey && other._name == _name;

  @override
  int get hashCode => _name.hashCode;

  // Never print the key.
  @override
  String toString() => 'LibraryKey(…)';
}
