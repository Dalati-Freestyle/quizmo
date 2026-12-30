/// A browser reads the pictures of its meme library one by one (#216).
library;

import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/device_meme_pictures.dart';
import 'package:quizmo/core/data/meme_library_repository.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/meme_server_store.dart';
import 'package:quizmo/core/net/picture_memory.dart';

Uint8List _png(int seed, [int length = 1000]) => Uint8List.fromList([
  137, 80, 78, 71, 13, 10, 26, 10, //
  for (var i = 8; i < length; i++) (seed * 31 + i) & 255,
]);

void main() {
  test('views that ask at the same time share one read', () async {
    var reads = 0;
    final store = DeviceMemePictures((id) async {
      reads++;
      return _png(1);
    });
    final both = await Future.wait([store.asset('a'), store.asset('a')]);
    expect(identical(both.first, both.last), isTrue);
    expect(reads, 1);
    expect(store.cachedAsset('a'), isNotNull);
    await store.asset('a');
    expect(reads, 1);
  });

  test('a picture that is gone is an error and asked for again', () async {
    Uint8List? stored;
    final store = DeviceMemePictures((id) async => stored);
    await expectLater(store.asset('a'), throwsA(isA<MemeServerException>()));
    stored = _png(1);
    expect(await store.asset('a'), stored);
  });

  test('the memory keeps the newest pictures within its limit', () {
    final memory = PictureMemory(2500);
    memory['a'] = _png(1);
    memory['b'] = _png(2);
    expect(memory['a'], isNotNull); // now newer than b
    memory['c'] = _png(3);
    expect(memory['b'], isNull);
    expect(memory['a'], isNotNull);
    memory['huge'] = _png(4, 5000);
    expect(memory['huge'], isNotNull);
    expect(memory['a'], isNull);
  });

  test('the index knows sets and templates, the bytes come by id', () async {
    final repository = MemeLibraryRepository.memory();
    final bytes = _png(5);
    var (library, set) = const MemeLibrary().createSet('Katzen');
    library = library.addToSet(set.id, [
      MemeImage(asset: MediaAsset.upload(bytes, 'png'), name: 'Mia'),
    ]);
    await repository.save(library);
    final index = await repository.loadIndex();
    final id = sha256.convert(bytes).toString();
    expect(index.sets.keys, library.sets.keys);
    expect(index.missing([library.sets[set.id]!.ref]), isEmpty);
    expect(index.images[id]!.name, 'Mia');
    expect(index.images[id]!.asset.hasData, isFalse);
    expect(await repository.readPicture(id), bytes);
    expect(await repository.readPicture('0' * 64), isNull);
  });

  test('a fetched picture holds its bytes once', () {
    final bytes = _png(6);
    final asset = MediaAsset.fetched(
      id: sha256.convert(bytes).toString(),
      mimeType: 'image/png',
      bytes: bytes,
    );
    expect(identical(asset.bytes, bytes), isTrue);
    expect(MediaAsset.fromJson(asset.toJson()).bytes, bytes);
  });
}
