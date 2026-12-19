/// The media store counts what it stores for the import dialog (#199), also
/// when nobody passes `onProgress`.
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/import_progress.dart';
import 'package:quizmo/core/data/media_store.dart';

void main() {
  final media = {
    for (var i = 0; i < 4; i++) 'id$i': Uint8List.fromList([i]),
  };

  test('reports every stored medium without a listener of its own', () async {
    final steps = <(int, int)>[];
    await Progress.run(
      (step) => steps.add((step.done, step.total)),
      () => MemoryMediaStore().writeAll(media),
    );
    expect(steps, [(1, 4), (2, 4), (3, 4), (4, 4)]);
  });

  test('a listener gets the same numbers', () async {
    final heard = <(int, int)>[];
    await MemoryMediaStore().writeAll(
      media,
      onProgress: (done, total) => heard.add((done, total)),
    );
    expect(heard, [(1, 4), (2, 4), (3, 4), (4, 4)]);
  });
}
