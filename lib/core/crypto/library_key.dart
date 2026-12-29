/// The key of the fixed meme sets on a server (#228): the operator creates it
/// with `tool/import_meme_store.dart` and gives it to the installed apps that
/// host.
///
/// The web app must never contain this file: the server delivers the web app
/// and would get at the key (`test/core/web_app_contents_test.dart`).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hashes;
import 'package:cryptography/cryptography.dart';

import 'media_vault.dart';
import 'session_code.dart' show UnsupportedCodeException;
import 'streaming_aead.dart';

/// 32 secret bytes from which every address and every key of the library
/// follows. Nobody without them finds, recognises or opens a block.
final class LibraryKey {
  /// Uses [bytes] as the key.
  LibraryKey(List<int> bytes)
    : _bytes = Uint8List.fromList(bytes),
      _vault = MediaVault(bytes);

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

  final Uint8List _bytes;
  final MediaVault _vault;

  /// Content of the key file and of the QR code.
  String get text => [_kind, _version, _encode(_bytes)].join('|');

  static String _encode(List<int> bytes) =>
      base64UrlEncode(bytes).replaceAll('=', '');

  Future<String> _block(String name) async {
    final id =
        await Hkdf(
          hmac: Hmac.sha256(),
          outputLength: StreamingAead.keyBytes,
        ).deriveKey(
          secretKey: SecretKey(_bytes),
          info: utf8.encode('quizmo/library/1/$name'),
        );
    return _encode(await id.extractBytes());
  }

  /// Address of the list of sets.
  Future<String> catalogBlock() => _block('catalog');

  /// Address of the set file whose content has the SHA-256 [hash].
  Future<String> setBlock(String hash) => _block('set/$hash');

  /// The grant for the picture, video or poster [assetId]. It opens this one
  /// file only, so guests may get it.
  Future<BlockGrant> grantFor(String assetId, String mimeType) async =>
      _vault.grant(
        blockId: await _block('asset/$assetId'),
        assetId: assetId,
        mimeType: mimeType,
      );

  /// Encrypts [bytes] for the address [blockId].
  Future<Uint8List> seal(String blockId, Uint8List bytes) async =>
      MediaVault.sealFor(await _grant(blockId, bytes), bytes);

  Future<BlockGrant> _grant(String blockId, Uint8List bytes) => _vault.grant(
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
  bool operator ==(Object other) => other is LibraryKey && other.text == text;

  @override
  int get hashCode => text.hashCode;

  // Never print the key.
  @override
  String toString() => 'LibraryKey(…)';
}
