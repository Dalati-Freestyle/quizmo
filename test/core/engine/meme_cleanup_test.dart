/// Rules of the clean up (#196): order, decisions, undo, applying.
library;

import 'dart:convert';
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

  test('proposals, mostly bad, unrated, then what people rated (#221)', () {
    final order = [
      proposed.id,
      half.id, // 2 of 3 bad
      unrated.id,
      good.id, // 3 verdicts
      bad.id, // 5 verdicts, more good than bad
      worse.id, // 14 verdicts, more good than bad
    ];
    expect(memeCleanupQueue(library()), order);
    expect(memeCleanupQueue(library()), order, reason: 'always the same');
  });

  group('priority (#221)', () {
    const none = MemeTemplateFeedback();
    int of(MemeTemplateFeedback feedback) => memeCleanupPriority(feedback);
    MemeTemplateFeedback proposal(MemeTemplateFeedback on) =>
        on.withProposal(const [_box], now);

    test('1: a new proposal brings even a loved template to the front', () {
      final loved = proposal(
        const MemeTemplateFeedback(good: 40, reviews: 9, used: 90),
      );
      expect(of(loved), greaterThan(of(const MemeTemplateFeedback(bad: 99))));
      expect(memeCleanupReason(loved), MemeCleanupReason.newProposal);
      // Dealt with: no longer new.
      final kept = loved.reviewed(now.add(const Duration(days: 1)));
      expect(of(kept), lessThan(of(none)));
    });

    test('mostly bad and not looked at stays in front, worst first', () {
      const bad = MemeTemplateFeedback(good: 1, bad: 3);
      const worse = MemeTemplateFeedback(good: 1, bad: 4);
      expect(of(worse), greaterThan(of(bad)));
      expect(
        of(bad),
        greaterThan(of(const MemeTemplateFeedback(rerolled: 99))),
      );
      expect(memeCleanupReason(bad), MemeCleanupReason.mostlyBad);
      expect(of(bad.reviewed(now)), lessThan(of(none)));
    });

    test('2: looked at or rated goes back strongly', () {
      expect(of(const MemeTemplateFeedback(reviews: 1)), lessThan(of(none)));
      expect(
        of(const MemeTemplateFeedback(reviews: 2)),
        lessThan(of(const MemeTemplateFeedback(reviews: 1))),
      );
      expect(
        of(const MemeTemplateFeedback(good: 1, bad: 1)),
        lessThan(of(none)),
      );
    });

    test('3: mostly good goes back further', () {
      expect(
        of(const MemeTemplateFeedback(good: 3, bad: 1)),
        lessThan(of(const MemeTemplateFeedback(good: 2, bad: 2))),
      );
    });

    test('4: often used goes back, but less than a look', () {
      const used = MemeTemplateFeedback(used: 5);
      expect(of(used), lessThan(of(none)));
      expect(of(used), greaterThan(of(const MemeTemplateFeedback(reviews: 1))));
    });

    test('often drawn away comes forward a little', () {
      const away = MemeTemplateFeedback(rerolled: 6);
      expect(of(away), greaterThan(of(none)));
      expect(memeCleanupReason(away), MemeCleanupReason.oftenRerolled);
      expect(
        of(const MemeTemplateFeedback(rerolled: 40, reviews: 2)),
        lessThan(of(none)),
      );
    });

    test('the reasons of the rest', () {
      expect(memeCleanupReason(none), MemeCleanupReason.neverReviewed);
      expect(
        memeCleanupReason(const MemeTemplateFeedback(good: 5, bad: 1)),
        MemeCleanupReason.someBad,
      );
      expect(
        memeCleanupReason(const MemeTemplateFeedback().withReview()),
        MemeCleanupReason.again,
      );
    });
  });

  group('looks of a person (#219)', () {
    int reviews(MemeLibrary library, MemeImage image) =>
        library.feedback[image.id]?.reviews ?? 0;

    test('keeping and editing count once, putting off does not', () {
      final session = MemeCleanup([good.id, bad.id, half.id, unrated.id])
        ..edit(good.id, const [_box])
        ..decide(MemeCleanupChoice.keep) // kept and edited: one look
        ..edit(bad.id, const [_box])
        ..decide(MemeCleanupChoice.later) // edited only
        ..decide(MemeCleanupChoice.later)
        ..decide(MemeCleanupChoice.keep)
        ..undo();
      final resumed = MemeCleanup.resume(
        library(),
        jsonDecode(jsonEncode(session.toJson())) as Map<String, dynamic>,
      )!;
      final after = applyMemeCleanup(library(), resumed, now: now);
      expect(reviews(after, good), 1);
      expect(reviews(after, bad), 1);
      expect(reviews(after, half), 0);
      expect(reviews(after, unrated), 0, reason: 'taken back');
      // Editing without keeping does not hide the template.
      expect(memeCleanupQueue(after), contains(bad.id));

      final again = MemeCleanup([good.id])..decide(MemeCleanupChoice.keep);
      final twice = applyMemeCleanup(after, again, now: now);
      expect(reviews(twice, good), 2);
      final (merged, _) = twice.mergeSets(twice.sets.keys.toSet(), 'Alle');
      expect(reviews(merged, good), 2);
      expect(reviews(MemeLibrary.decode(merged.encode()), good), 2);
    });

    test('a template kept before reviews were counted starts with one', () {
      final old = MemeTemplateFeedback.fromJson({
        'good': 2,
        'reviewedAtMicros': at.microsecondsSinceEpoch,
      });
      expect(old.reviews, 1);
      expect(old.good, 2);
      expect(MemeTemplateFeedback.fromJson(old.toJson()), old);
      expect(MemeTemplateFeedback.fromJson(const {'bad': 1}).reviews, 0);
    });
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
    final session = MemeCleanup([worse.id, half.id, bad.id, proposed.id])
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

  group('resume (#200)', () {
    MemeCleanup? again(MemeLibrary library, MemeCleanup session) =>
        MemeCleanup.resume(
          library,
          jsonDecode(jsonEncode(session.toJson())) as Map<String, dynamic>,
        );

    test('same template, decisions, boxes and undo', () {
      final stored = library();
      final session = MemeCleanup(memeCleanupQueue(stored))
        ..decide(MemeCleanupChoice.remove)
        ..decide(MemeCleanupChoice.later)
        ..decide(MemeCleanupChoice.keep)
        ..edit(good.id, const [_box]);
      final next = again(stored, session)!;
      expect(next.queue, session.queue);
      expect(next.current, good.id);
      expect(next.choices, session.choices);
      expect(next.edits, session.edits);
      next.undo();
      expect(next.current, unrated.id);
      expect(next.kept, isEmpty);
    });

    test('a changed library: gone templates drop out, new ones join', () {
      final before = library();
      final session = MemeCleanup(memeCleanupQueue(before))
        ..decide(MemeCleanupChoice.remove)
        ..decide(MemeCleanupChoice.keep);
      final fresh = _template(99);
      final changed = before
          .deleteTemplates({proposed.id})
          .addToSet(before.sets.keys.first, [fresh])
          // Now the worst one, but the place stays where it was.
          .withFeedback({good.id: MemeTemplateFeedback(bad: 50, lastAt: now)});
      final next = again(changed, session)!;
      expect(next.removed, isEmpty);
      expect(next.kept, {half.id});
      expect(next.current, unrated.id);
      expect(next.queue, contains(fresh.id));
      expect(next.queue.toSet(), hasLength(next.queue.length));
    });

    test('nothing decided, nothing to go on with', () {
      final stored = library();
      expect(again(stored, MemeCleanup(memeCleanupQueue(stored))), isNull);
    });

    test('after applying, an old progress changes nothing', () {
      final stored = library();
      final session = MemeCleanup(memeCleanupQueue(stored))
        ..decide(MemeCleanupChoice.remove);
      final applied = applyMemeCleanup(stored, session, now: now);
      expect(again(applied, session), isNull);
    });
  });
}
