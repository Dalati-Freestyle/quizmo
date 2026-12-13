/// `MediaAsset.upload` keeps the raw bytes (no Base64 copy until a file or
/// the wire asks for it) and still refuses bytes that are no such file.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/models.dart';

final _png = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, 1, 2, 3]);

void main() {
  test('an upload holds the raw bytes and encodes Base64 only on demand', () {
    final asset = MediaAsset.upload(_png, 'png');
    expect(asset.id, sha256.convert(_png).toString());
    expect(asset.mimeType, 'image/png');
    expect(identical(asset.bytes, _png), isTrue);
    expect(asset.data, base64Encode(_png));
    expect(
      asset,
      MediaAsset(id: asset.id, mimeType: 'image/png', data: asset.data),
    );
    expect(asset.toJson()['data'], base64Encode(_png));
  });

  test('bytes that do not fit the format or are empty are refused', () {
    expect(
      () => MediaAsset.upload(Uint8List.fromList(utf8.encode('no png')), 'png'),
      throwsA(isA<JsonContractException>()),
    );
    expect(
      () => MediaAsset.upload(Uint8List(0), 'png'),
      throwsA(isA<JsonContractException>()),
    );
    expect(
      () => MediaAsset.upload(_png, 'exe'),
      throwsA(isA<JsonContractException>()),
    );
  });
}
