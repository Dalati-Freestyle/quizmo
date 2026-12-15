/// Rules of the clean up (#196): order, decisions, undo, applying.
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/core/engine/meme_cleanup.dart';
import 'package:quizmo/core/models/models.dart';

MemeImage _template(int width) => MemeImage(
  asset: MediaAsset.upload(
    Uint8List.fromList(img.encodePng(img.Image(width: width, height: 40))),
    'png',
  ),
  name: 'meme$width',
);

const _box = MemeTextBox(left: 0.1, top: 0.4, right: 0.6, bottom: 0.6);

void main() {
  final at = DateTime.utc(2026, 12, 1);
  final now = DateTime.utc(2026, 12, 15);
  final [good, unrated, proposed, bad, worse, half] = [
    for (var i = 0; i < 6; i++) _template(80 + i),
  ];
  final feedback = {
    good.id: MemeTemplateFeedback(good: 3, lastAt: at),
    proposed.id: MemeTemplateFeedback(
      proposals: [
        MemeBoxProposal(boxes: const [_box], count: 2, lastAt: at),
      ],
    ),
    bad.id: MemeTemplateFeedback(good: 3, bad: 2, lastAt: at),
    half.id: MemeTemplateFeedback(good: 1, bad: 2, lastAt: at),
    worse.id: MemeTemplateFeedback(good: 9, bad: 5, lastAt: at),
  };

  MemeLibrary library() {
    final (a, first) = const MemeLibrary().createSet('A');
    final (b, second) = a
        .addToSet(first.id, [good, unrated, proposed, bad, worse, half])
        .createSet('B');
    return b.addToSet(second.id, [bad, good]).withFeedback(feedback);
  }

  test('bad ones first, then proposals, unrated and good ones', () {
    expect(memeCleanupQueue(library()), [
      worse.id, // 5 bad
      half.id, // 2 bad, the higher share
      bad.id,
      proposed.id,
      unrated.id,
      good.id,
    ]);
  });

  test('undo takes a decision back and keeps the edited boxes', () {
    final session = MemeCleanup(['a', 'b'])
      ..edit('a', const [_box])
      ..decide(MemeCleanupChoice.remove);
    expect(session.removed, {'a'});
    expect(session.changed, isEmpty, reason: 'deleted, not changed');
    session.undo();
    expect(session.current, 'a');
    expect(session.removed, isEmpty);
    expect(session.changed, {'a'});
    session
      ..decide(MemeCleanupChoice.later)
      ..decide(MemeCleanupChoice.remove)
      ..rescue('b');
    expect(session.current, isNull);
    expect(session.kept, {'b'});
  });

  test('applying deletes from every set, saves boxes, marks kept ones', () {
    final before = library();
    final queue = memeCleanupQueue(before);
    final session = MemeCleanup(queue)
      ..decide(MemeCleanupChoice.remove) // worse
      ..decide(MemeCleanupChoice.keep) // half
      ..decide(MemeCleanupChoice.remove) // bad, in both sets
      ..edit(proposed.id, const [_box])
      ..decide(MemeCleanupChoice.keep);
    final after = applyMemeCleanup(before, session, now: now);
    for (final id in [worse.id, bad.id]) {
      expect(after.images.containsKey(id), isFalse);
      expect(after.feedback.containsKey(id), isFalse);
      expect(after.sets.values.any((s) => s.imageIds.contains(id)), isFalse);
    }
    for (final set in after.sets.values) {
      expect(set.versionId, isNot(before.sets[set.id]!.versionId));
    }
    expect(after.images[proposed.id]!.boxes, [_box]);
    expect(after.feedback[proposed.id]!.proposals, isEmpty, reason: 'taken');
    expect(memeCleanupQueue(after), [unrated.id, good.id]);
    // New bad verdicts bring a kept template back; good ones do not.
    MemeLibrary plus(MemeTemplateFeedback more) =>
        after.withFeedback({half.id: more});
    expect(
      memeCleanupQueue(plus(MemeTemplateFeedback(bad: 1, lastAt: now))).first,
      half.id,
    );
    expect(
      memeCleanupQueue(plus(MemeTemplateFeedback(good: 1, lastAt: now))),
      isNot(contains(half.id)),
    );
    expect(memeCleanupQueue(after, all: true).first, half.id);
    // The mark survives storage.
    expect(
      MemeLibrary.decode(after.encode()).feedback[half.id],
      after.feedback[half.id],
    );
  });

  test('boxes alone keep the set version; nothing decided, no change', () {
    final before = library();
    final edited = MemeCleanup(memeCleanupQueue(before))
      ..edit(bad.id, const [_box]);
    final after = applyMemeCleanup(before, edited, now: now);
    expect(after.images[bad.id]!.boxes, [_box]);
    expect(after.sets, before.sets);
    final idle = MemeCleanup(memeCleanupQueue(before));
    expect(idle.hasChanges, isFalse);
    expect(applyMemeCleanup(before, idle, now: now), before);
  });

  test('a picture of a set in the trash stays stored for that set', () {
    final trashed = library();
    final b = trashed.sets.values.firstWhere((set) => set.name == 'B');
    final before = trashed.trashSet(b.id);
    final session = MemeCleanup([bad.id, worse.id])
      ..decide(MemeCleanupChoice.remove)
      ..decide(MemeCleanupChoice.remove);
    final after = applyMemeCleanup(before, session, now: now);
    expect(after.images.containsKey(bad.id), isTrue);
    expect(after.images.containsKey(worse.id), isFalse);
    expect(after.restoreSet(b.id).imagesOf(b), hasLength(2));
  });
}
