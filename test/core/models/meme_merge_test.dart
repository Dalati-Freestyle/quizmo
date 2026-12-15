/// Merging meme sets (#198): no template lost or doubled, quizzes follow.
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/core/data/meme_import.dart';
import 'package:quizmo/core/models/models.dart';

MemeImage _template(int width) => MemeImage(
  asset: MediaAsset.upload(
    Uint8List.fromList(img.encodePng(img.Image(width: width, height: 10))),
    'png',
  ),
  name: 'meme$width',
);

Quiz _quiz(List<MemeSetRef> sets) => Quiz(
  id: 'q',
  name: 'n',
  description: 'd',
  category: 'c',
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
  format: MemeFormat(sets: sets),
);

void main() {
  final [a, b, c, d] = [for (var i = 0; i < 4; i++) _template(20 + i)];
  late MemeLibrary library;
  late MemeSet cats, dogs, other;

  setUp(() {
    library = const MemeLibrary();
    MemeSet add(String name, List<MemeImage> images) {
      final (next, set) = library.createSet(name);
      library = next.addToSet(set.id, images);
      return library.sets[set.id]!;
    }

    cats = add('Katzen', [a, b]);
    dogs = add('Hunde', [b, c]);
    other = add('Rest', [d]);
  });

  test('every template once, the old sets in the trash', () {
    const box = MemeTextBox(left: 0.1, top: 0.1, right: 0.5, bottom: 0.3);
    library = library.withImage(b.copyWith(boxes: const [box]));
    final (next, merged) = library.mergeSets({cats.id, dogs.id}, ' Tiere ');
    expect(merged.name, 'Tiere');
    expect(merged.validationErrors, isEmpty);
    expect(merged.imageIds, [b.id, c.id, a.id]); // Hunde, then Katzen
    expect(next.sets.keys, unorderedEquals([merged.id, other.id]));
    expect(next.trashedSets, unorderedEquals([cats, dogs]));
    expect(next.images[b.id]!.boxes, [box]);
    // Emptying the trash keeps the templates of the new set.
    final purged = next.purgeTrash();
    expect(purged.imagesOf(merged), hasLength(3));
    expect(next.restoreSet(cats.id).sets[cats.id], cats);
  });

  test('needs two known sets and a name', () {
    expect(() => library.mergeSets({cats.id}, 'x'), throwsArgumentError);
    expect(() => library.mergeSets({cats.id, '?'}, 'x'), throwsArgumentError);
    expect(
      () => library.mergeSets({cats.id, dogs.id}, '  '),
      throwsArgumentError,
    );
  });

  test('quizzes play the new set once, in the place of the first', () {
    final (_, merged) = library.mergeSets({cats.id, dogs.id}, 'Tiere');
    final ids = {cats.id, dogs.id};
    List<MemeSetRef> follow(List<MemeSetRef> sets) =>
        (withMergedSets(_quiz(sets), ids, merged.ref).format as MemeFormat)
            .sets;
    expect(follow([other.ref, dogs.ref, cats.ref]), [other.ref, merged.ref]);
    expect(follow([cats.ref]), [merged.ref]);
    final untouched = _quiz([other.ref]);
    expect(withMergedSets(untouched, ids, merged.ref), same(untouched));
  });
}
