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
}
