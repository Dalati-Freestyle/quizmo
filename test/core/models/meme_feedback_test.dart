/// Template feedback across every party (#140): verdicts and box proposals
/// add up in the library; the host applies, drops or removes.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/models.dart';

MemeImage _image(String id) => MemeImage(
  asset: MediaAsset(id: id.padRight(64, '0'), mimeType: 'image/png'),
);

void main() {
  final a = _image('a');
  final b = _image('b');
  const extra = MemeTextBox(left: 0.1, top: 0.4, right: 0.6, bottom: 0.6);
  final at = DateTime.utc(2026, 12, 13);

  MemeState party() => MemeState(
    sets: const [],
    templates: {a.id: a, b.id: b},
    templateVerdicts: {
      a.id: {
        'p1': MemeTemplateVerdict.bad,
        'p2': MemeTemplateVerdict.bad,
        'p3': MemeTemplateVerdict.good,
      },
    },
    boxSuggestions: [
      MemeBoxSuggestion(
        imageId: b.id,
        playerId: 'p1',
        round: 1,
        boxes: [MemeTextBox.classic.first, extra],
      ),
      MemeBoxSuggestion(
        imageId: b.id,
        playerId: 'p2',
        round: 2,
        boxes: [MemeTextBox.classic.first, extra],
      ),
    ],
  );

  MemeLibrary library() {
    final (lib, set) = const MemeLibrary().createSet('s');
    return lib.addToSet(set.id, [a, b]);
  }

  test('a party becomes feedback that adds up over parties', () {
    final feedback = memeFeedbackOf(party(), at);
    expect(feedback[a.id]!.bad, 2);
    expect(feedback[a.id]!.good, 1);
    expect(feedback[b.id]!.proposals.single.count, 2);
    final twice = library().withFeedback(feedback).withFeedback(feedback);
    expect(twice.feedback[a.id]!.bad, 4);
    expect(twice.feedback[b.id]!.proposals.single.count, 4);
    // Kept with the library, never with player names.
    final restored = MemeLibrary.fromJson(twice.toJson());
    expect(restored.feedback, twice.feedback);
    expect(twice.toJson().toString(), isNot(contains('p1')));
  });

  test('a proposal is taken, dropped, templates are removed', () {
    final withFeedback = library().withFeedback(memeFeedbackOf(party(), at));
    final proposal = withFeedback.feedback[b.id]!.proposals.single;
    final applied = withFeedback.applyProposal(b.id, proposal);
    expect(applied.images[b.id]!.boxes, proposal.boxes);
    expect(applied.feedback.containsKey(b.id), isFalse);
    // A box change keeps the set version.
    expect(
      applied.sets.values.single.versionId,
      withFeedback.sets.values.single.versionId,
    );

    final removed = withFeedback.removeTemplates({a.id});
    expect(removed.sets.values.single.imageIds, [b.id]);
    expect(removed.feedback.containsKey(a.id), isFalse);
    expect(removed.purgeTrash().images.containsKey(a.id), isFalse);
  });

  group('counts of several devices (#223)', () {
    MemeTemplateFeedback sent(MemeTemplateFeedback value, String from) =>
        MemeTemplateFeedback.fromJson(value.sentFrom(from).toJson());

    test('merging again, in either direction, counts nothing twice', () {
      var phone = const MemeTemplateFeedback(
        bad: 2,
        used: 3,
      ).withProposal(const [extra], at);
      var pc = const MemeTemplateFeedback(
        bad: 1,
        rerolled: 4,
      ).withProposal(const [extra], at).withProposal(const [extra], at);
      for (var round = 0; round < 3; round++) {
        pc = pc.mergedWith(sent(phone, 'phone').receivedOn('pc'));
        phone = phone.mergedWith(sent(pc, 'pc').receivedOn('phone'));
        for (final device in [phone, pc]) {
          expect(device.bad, 3);
          expect((device.used, device.rerolled), (3, 4));
          expect(device.proposals.single.count, 3);
        }
      }
      // New counts of one device arrive once.
      phone = phone.withVerdicts(0, 5, at);
      pc = pc.mergedWith(sent(phone, 'phone').receivedOn('pc'));
      pc = pc.mergedWith(sent(phone, 'phone').receivedOn('pc'));
      expect(pc.bad, 8);
      expect(MemeTemplateFeedback.fromJson(pc.toJson()), pc);
    });

    test('taking over the sender keeps its own counts apart', () {
      const phone = MemeTemplateFeedback(good: 2, reviews: 1);
      final pc = sent(phone, 'phone').receivedOn('pc');
      expect((pc.good, pc.reviews), (2, 1));
      expect(pc.own.good, 0);
      // And back again: nothing doubles.
      final back = phone.mergedWith(sent(pc, 'pc').receivedOn('phone'));
      expect(back.good, 2);
    });

    test('what one device dealt with stays dealt with', () {
      final kept = const MemeTemplateFeedback(bad: 2).reviewed(at);
      const other = MemeTemplateFeedback(bad: 3);
      final merged = kept.mergedWith(sent(other, 'pc').receivedOn('phone'));
      expect(merged.reviewedAt, at);
      expect(merged.openBad, 3, reason: 'nobody looked at those');
      expect(merged.mergedWith(sent(other, 'pc').receivedOn('phone')), merged);
    });
  });

  test('discarded feedback keeps how often a template was played', () {
    final library_ = library().withFeedback({
      a.id: const MemeTemplateFeedback(bad: 2, used: 4, rerolled: 1),
    });
    final discarded = library_.withTemplateFeedback(
      a.id,
      library_.feedback[a.id]!.discarded(),
    );
    expect(discarded.feedback[a.id]!.isEmpty, isTrue);
    expect(discarded.feedback[a.id]!.used, 4);
    expect(library_.deleteTemplates({a.id}).feedback, isEmpty);
  });

  test('a party brings how often templates were used and drawn away', () {
    final state = party().copyWith(
      rerolledCounts: {a.id: 2},
      handedInCounts: {b.id: 3},
    );
    final stored = library().withFeedback(memeFeedbackOf(state, at));
    expect(stored.feedback[a.id]!.rerolled, 2);
    expect(stored.feedback[a.id]!.bad, 2);
    expect(stored.feedback[b.id]!.used, 3);
    expect(MemeState.fromJson(state.toJson()).rerolledCounts, {a.id: 2});
    for (final guest in [state.forGuests(), state.personalizedFor('p1')]) {
      expect(guest.rerolledCounts, isEmpty);
      expect(guest.handedInCounts, isEmpty);
    }
    // The next party of the same lobby starts with them, counted once.
    expect(state.reset().handedInCounts, {b.id: 3});
  });
}
