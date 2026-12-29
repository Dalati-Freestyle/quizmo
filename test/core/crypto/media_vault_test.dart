import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/crypto/media_vault.dart';
import 'package:quizmo/core/crypto/streaming_aead.dart';

void main() {
  final picture = Uint8List.fromList([
    for (var i = 0; i < 100000; i++) i * 31 % 251,
  ]);

  test('a block opens with its grant, whatever medium it holds', () async {
    final vault = MediaVault.random();
    for (final (bytes, mime) in [
      (picture, 'image/webp'),
      (Uint8List.fromList(utf8.encode('a sound')), 'audio/mpeg'),
      (Uint8List(0), 'video/mp4'),
    ]) {
      final sealed = await vault.seal(bytes, mimeType: mime);
      final grant = BlockGrant.fromJson(
        jsonDecode(jsonEncode(sealed.grant.toJson())) as Map<String, dynamic>,
      );
      expect(await grant.open(sealed.block), bytes);
      expect(grant.mimeType, mime);
    }
  });

  test('block and id tell nothing about the medium', () async {
    final vault = MediaVault.random();
    final one = await vault.seal(picture, mimeType: 'image/png');
    final two = await vault.seal(picture, mimeType: 'image/png');
    expect(one.grant.blockId, isNot(two.grant.blockId));
    expect(one.grant.key, isNot(two.grant.key));
    final hash = sha256.convert(picture);
    expect(one.grant.blockId, isNot(contains('$hash')));
    // Sizes close to each other look the same.
    final close = await vault.seal(
      Uint8List.sublistView(picture, 0, picture.length - 300),
      mimeType: 'image/png',
    );
    expect(close.block.length, one.block.length);
  });

  test('a block under another id or with another grant stays shut', () async {
    final vault = MediaVault.random();
    final one = await vault.seal(picture, mimeType: 'image/png');
    final two = await vault.seal(Uint8List(100000), mimeType: 'image/png');
    Future<void> refused(BlockGrant grant, Uint8List block) =>
        expectLater(grant.open(block), throwsA(isA<DamagedDataException>()));
    await refused(one.grant, two.block);
    BlockGrant changed({String? block, String? asset}) => BlockGrant(
      blockId: block ?? one.grant.blockId,
      key: one.grant.key,
      assetId: asset ?? one.grant.assetId,
      mimeType: 'image/png',
    );
    await refused(changed(block: two.grant.blockId), one.block);
    // The right key, but not the promised picture.
    await refused(changed(asset: two.grant.assetId), one.block);
    expect(await changed().open(one.block), picture);
  });

  test('the main key gives the same grant again, another key never', () async {
    final key = randomBytes(32);
    final sealed = await MediaVault(key).seal(picture, mimeType: 'image/png');
    Future<BlockGrant> grantOf(MediaVault vault) => vault.grant(
      blockId: sealed.grant.blockId,
      assetId: sealed.grant.assetId,
      mimeType: 'image/png',
    );
    expect(await grantOf(MediaVault(key)), sealed.grant);
    expect((await grantOf(MediaVault.random())).key, isNot(sealed.grant.key));
    expect(() => MediaVault([1, 2, 3]), throwsArgumentError);
  });

  test('keys never show up in a printed grant or vault', () async {
    final sealed = await MediaVault.random().seal(
      picture,
      mimeType: 'image/png',
    );
    expect('${sealed.grant}', isNot(contains(sealed.grant.key)));
    expect('${MediaVault.random()}', 'MediaVault(…)');
  });

  test('a grant from the wire is checked', () {
    final good = {
      'block': 'a' * 43,
      'key': 'b' * 43,
      'asset': 'c' * 64,
      'mime': 'image/png',
    };
    expect(BlockGrant.fromJson(good).toJson(), good);
    for (final bad in [
      {'block': '../../etc'},
      {'key': 'short'},
      {'asset': 'Z' * 64},
    ]) {
      expect(
        () => BlockGrant.fromJson({...good, ...bad}),
        throwsFormatException,
      );
    }
  });

  test('padding: never shorter, at most 12 % more, few sizes', () {
    expect([0, 1, 2, 8, 9].map(paddedLength), [0, 1, 2, 8, 10]);
    final sizes = <int>{};
    for (var length = 1; length < 300000; length += 7) {
      final padded = paddedLength(length);
      expect(padded, greaterThanOrEqualTo(length));
      expect(padded, lessThanOrEqualTo(length * 1.12 + 1));
      expect(paddedLength(padded), padded);
      sizes.add(padded);
    }
    expect(sizes.length, lessThan(300));
    // Beyond 32 bits.
    expect(paddedLength(5000000000), 5033164800);
  });
}
