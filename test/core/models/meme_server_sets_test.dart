/// Model side of server-hosted meme sets (#116): templates as metadata
/// without bytes, the runtime mark of server sets in the party state and
/// assets built from bytes that were fetched by id.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/models.dart';

String _id(String seed) => seed.padRight(64, '0');

final _png = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, 1, 2, 3]);

void main() {
  group('a template without bytes', () {
    test('is read from the metadata a server sends', () {
      final image = MemeImage.fromJson({
        'asset': {'id': _id('a'), 'mimeType': 'video/mp4'},
        'poster': {'id': _id('b'), 'mimeType': 'image/webp'},
        'name': 'loop',
        'boxes': [
          {'left': 0.1, 'top': 0.1, 'right': 0.9, 'bottom': 0.3},
        ],
      });
      expect(image.id, _id('a'));
      expect(image.asset.data, isNull);
      expect(image.isVideo, isTrue);
      expect(image.poster!.id, _id('b'));
      expect(image.stillBytes, isNull);
      expect(image.boxes, hasLength(1));
      // What the server sends is what the app writes without bytes.
      expect(MemeImage.fromJson(image.toJson(includeData: false)), image);
    });

    test('keeps the poster as a reference', () {
      final poster = MediaAsset.upload(_png, 'png');
      final video = MemeImage(
        asset: MediaAsset(id: _id('a'), mimeType: 'video/mp4', data: 'AAAA'),
        poster: poster,
        name: 'loop',
      );
      final bare = video.withoutData();
      expect(bare.asset.data, isNull);
      expect(bare.poster!.id, poster.id);
      expect(bare.poster!.mimeType, 'image/png');
      expect(bare.poster!.data, isNull);
      expect(
        const MemeImage(
          asset: MediaAsset(id: 'x', mimeType: 'image/png'),
        ).withoutData().poster,
        isNull,
      );
    });
  });

  group('the party state', () {
    const local = MemeSetRef(id: 'mine', versionId: 'm1', name: 'Meine');
    const quizRef = MemeSetRef(id: 'big', versionId: 'old', name: 'Kiste');
    const serverRef = MemeSetRef(id: 'big', versionId: 'new', name: 'Kiste 2');
    final template = MemeImage(
      asset: MediaAsset(id: _id('a'), mimeType: 'image/png'),
    );

    MemeState start() => MemeState.start(
      const MemeFormat(sets: [local, quizRef]),
      [template],
      serverSets: const [serverRef],
    );

    test('marks the sets that live on the server', () {
      final state = start();
      expect(state.serverSetIds, {'big'});
      expect(state.sets, [local, serverRef]);
      expect(state.localSets, [local]);
      expect(state.usesServerSets, isTrue);
      final plain = MemeState.start(const MemeFormat(sets: [local]), [
        template,
      ]);
      expect(plain.serverSetIds, isEmpty);
      expect(plain.usesServerSets, isFalse);
      expect(plain.localSets, [local]);
    });

    test('carries the mark through JSON, a reset and to guests', () {
      final state = start();
      final restored = MemeState.fromJson(
        jsonDecode(jsonEncode(state.toJson())) as JsonMap,
      );
      expect(restored, state);
      expect(restored.serverSetIds, {'big'});
      expect(state.reset().serverSetIds, {'big'});
      expect(state.forGuests().serverSetIds, {'big'});
      expect(state.personalizedFor('p1').serverSetIds, {'big'});
      final guest = MemeState.fromJson(
        jsonDecode(jsonEncode(state.forGuests().toJson())) as JsonMap,
      );
      expect(guest.serverSetIds, {'big'});
    });

    test('a state of an older version has no server sets', () {
      final json = MemeState.start(const MemeFormat(sets: [local]), [
        template,
      ]).toJson();
      expect(json.containsKey('serverSets'), isFalse);
      expect(MemeState.fromJson(json).serverSetIds, isEmpty);
    });
  });

  group('bytes fetched by id', () {
    test('become an asset without hashing or decoding again', () {
      final asset = MediaAsset.fetched(
        id: sha256.convert(_png).toString(),
        mimeType: 'image/png',
        bytes: _png,
      );
      expect(asset.bytes, same(_png));
      expect(asset.data, base64Encode(_png));
      // The same asset an upload of these bytes gives.
      expect(asset, MediaAsset.upload(_png, 'png'));
    });

    test('must look like their format', () {
      expect(
        () => MediaAsset.fetched(
          id: _id('a'),
          mimeType: 'image/jpeg',
          bytes: _png,
        ),
        throwsA(isA<JsonContractException>()),
      );
      expect(
        () => MediaAsset.fetched(
          id: _id('a'),
          mimeType: 'image/png',
          bytes: Uint8List.fromList(utf8.encode('<html>Login</html>')),
        ),
        throwsA(isA<JsonContractException>()),
      );
      expect(
        () => MediaAsset.fetched(id: 'x', mimeType: 'image/png', bytes: _png),
        throwsA(isA<JsonContractException>()),
      );
    });

    test('tell their picture format', () {
      expect(MediaAsset.sniffPictureType(_png), 'image/png');
      expect(
        MediaAsset.sniffPictureType(Uint8List.fromList([255, 216, 255, 0])),
        'image/jpeg',
      );
      expect(
        MediaAsset.sniffPictureType(
          Uint8List.fromList(utf8.encode('GIF89a....')),
        ),
        'image/gif',
      );
      expect(
        MediaAsset.sniffPictureType(
          Uint8List.fromList(utf8.encode('RIFF....WEBPVP8 ')),
        ),
        'image/webp',
      );
      expect(
        MediaAsset.sniffPictureType(
          Uint8List.fromList(utf8.encode('....ftypisom')),
        ),
        'video/mp4',
      );
      expect(
        MediaAsset.sniffPictureType(Uint8List.fromList(utf8.encode('<html>'))),
        isNull,
      );
    });
  });
}
