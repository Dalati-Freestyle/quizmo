/// What a sync of a meme set with the server decides: who changed what since
/// the last time.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/meme_set_sync.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/meme_server_store.dart';

const _box = MemeTextBox(left: 0.1, top: 0.1, right: 0.5, bottom: 0.3);
const _other = MemeTextBox(left: 0.2, top: 0.5, right: 0.9, bottom: 0.9);

MemeImage _meme(String letter, {List<MemeTextBox> boxes = const []}) =>
    MemeImage(
      asset: MediaAsset(id: letter * 64, mimeType: 'image/png'),
      name: letter,
      boxes: boxes,
    );

MemeServerSet _server(List<MemeImage> images, {String name = 'Kiste'}) =>
    MemeServerSet(id: 's', versionId: 'there', name: name, images: images);

MemeLibrary _library(List<MemeImage> images, {String name = 'Kiste'}) =>
    const MemeLibrary()
        .withImages(images)
        .withSet(
          MemeSet(
            id: 's',
            versionId: 'here',
            name: name,
            imageIds: [for (final image in images) image.id],
          ),
        );

void main() {
  final a = _meme('a');
  final b = _meme('b');
  final c = _meme('c');
  List<String> ids(Iterable<MemeImage> images) => [
    for (final image in images) image.name,
  ];

  /// The state after both had [images].
  MemeSyncBase baseOf(List<MemeImage> images) {
    final library = _library(images);
    final server = _server(images);
    return MemeSyncPlan.of(
      library,
      's',
      server,
      const MemeSyncBase(),
    ).apply(library, 's', server, 'h', const MemeSyncBase()).$2;
  }

  test('the first time nothing is taken for removed', () {
    final plan = MemeSyncPlan.of(
      _library([a, b]),
      's',
      _server([b, c]),
      const MemeSyncBase(),
    );
    expect(ids(plan.download), ['c']);
    expect(ids(plan.upload), ['a']);
    expect(plan.removedHere, isEmpty);
    expect(plan.removedThere, isEmpty);
  });

  test('later a missing template was removed by the side that lacks it', () {
    final base = baseOf([a, b]);
    final here = MemeSyncPlan.of(_library([a]), 's', _server([a, b]), base);
    expect(here.removedHere, {b.id});
    expect(here.download, isEmpty);

    final library = _library([a, b]);
    final server = _server([a]);
    final there = MemeSyncPlan.of(library, 's', server, base);
    expect(there.removedThere, {b.id});
    expect(there.upload, isEmpty);
    final (next, common) = there.apply(library, 's', server, 'h2', base);
    expect(next.sets['s']!.imageIds, [a.id]);
    expect(next.sets['s']!.versionId, 'there');
    expect(common.templates.keys, [a.id]);
  });

  test('a question stays open until it is answered', () {
    final base = baseOf([a, b]);
    final library = _library([a]);
    final server = _server([a, b]);
    final (next, common) = MemeSyncPlan.of(
      library,
      's',
      server,
      base,
    ).apply(library, 's', server, 'h', base);
    expect(MemeSyncPlan.of(next, 's', server, common).removedHere, {b.id});
  });

  test('text boxes go to the side that did not change them', () {
    final base = baseOf([a]);
    final mine = _meme('a', boxes: const [_box]);
    final theirs = _meme('a', boxes: const [_other]);
    expect(MemeSyncPlan.of(_library([mine]), 's', _server([a]), base).edited, [
      mine,
    ]);
    expect(MemeSyncPlan.of(_library([a]), 's', _server([theirs]), base).adopt, [
      theirs,
    ]);
    // Both changed them: the server wins.
    final both = MemeSyncPlan.of(
      _library([mine]),
      's',
      _server([theirs]),
      base,
    );
    expect(both.adopt, [theirs]);
    expect(both.edited, isEmpty);
    // The first time the server wins too, unless it has none yet.
    const none = MemeSyncBase();
    expect(
      MemeSyncPlan.of(_library([mine]), 's', _server([theirs]), none).adopt,
      [theirs],
    );
    expect(MemeSyncPlan.of(_library([mine]), 's', _server([a]), none).edited, [
      mine,
    ]);
  });

  test('a new name goes where the old one still is', () {
    final base = baseOf([a]);
    final here = MemeSyncPlan.of(
      _library([a], name: 'Neu'),
      's',
      _server([a]),
      base,
    );
    expect((here.givesName, here.takesName), (true, false));
    final there = MemeSyncPlan.of(
      _library([a]),
      's',
      _server([a], name: 'Neu'),
      base,
    );
    expect((there.givesName, there.takesName), (false, true));
  });

  test('boxes that only went through a conversion are the same', () {
    final drifted = _meme(
      'a',
      boxes: [
        MemeTextBox(
          left: _box.left + 1e-12,
          top: _box.top,
          right: _box.right,
          bottom: _box.bottom - 1e-12,
        ),
      ],
    );
    expect(
      memeLayoutPrint(drifted),
      memeLayoutPrint(_meme('a', boxes: const [_box])),
    );
  });
}
