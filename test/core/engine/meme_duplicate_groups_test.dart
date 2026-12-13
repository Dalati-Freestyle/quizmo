import 'dart:typed_data';

import 'package:quizmo/core/data/background.dart';
import 'package:quizmo/core/engine/meme_duplicates.dart';
import 'package:flutter_test/flutter_test.dart';

MemePictureInfo _info(List<int> hash) =>
    MemePictureInfo(hash: Uint8List.fromList(hash), width: 1, height: 1);

void main() {
  test('hashDistance counts differing bits', () {
    final a = Uint8List.fromList([0, 0, 0, 0, 0, 0, 0, 0]);
    final b = Uint8List.fromList([0xFF, 1, 0, 0, 0, 0, 0, 0x80]);
    expect(hashDistance(a, b), 10);
    expect(hashDistance(b, b), 0);
  });

  test('pairs found once regroup for every smaller sensitivity', () {
    final infos = {
      'a': _info([0, 0, 0, 0, 0, 0, 0, 0]),
      'b': _info([0x0F, 0, 0, 0, 0, 0, 0, 0]), // 4 from a
      'c': _info([0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]),
      'd': _info([0x3F, 0, 0, 0, 0, 0, 0, 0]), // 6 from a, 2 from b
      'e': _info([0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFE]),
    };
    final ids = infos.keys.toList();
    final pairs = similarMemePairs(infos);
    for (final distance in [0, 1, 2, 4, 6, 20]) {
      expect(
        groupsOfPairs(ids, pairs, maxDistance: distance),
        similarMemeGroups(infos, maxDistance: distance),
        reason: 'distance $distance',
      );
    }
    expect(groupsOfPairs(ids, pairs, maxDistance: 1), [
      ['c', 'e'],
    ]);
    expect(groupsOfPairs(ids, pairs, maxDistance: 2), [
      ['b', 'd'],
      ['c', 'e'],
    ]);
    expect(groupsOfPairs(ids, pairs, maxDistance: 4), [
      ['a', 'b', 'd'],
      ['c', 'e'],
    ]);
  });

  test('runInBackground returns results and rethrows errors', () async {
    runBackgroundWorkInline = false; // the real isolate
    addTearDown(() => runBackgroundWorkInline = true);
    expect(await runInBackground(() => 6 * 7), 42);
    await expectLater(
      runInBackground<int>(() => throw const FormatException('broken')),
      throwsA(isA<FormatException>()),
    );
  });
}
