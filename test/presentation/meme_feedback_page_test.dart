/// The central template feedback (#140): bad templates first, proposals
/// with their counts, apply and remove several at once.
library;

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/core/data/meme_library_repository.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/memes/meme_feedback_page.dart';
import 'package:quizmo/presentation/memes/meme_library_access.dart';

MemeImage _template(int width) => MemeImage(
  asset: MediaAsset.upload(
    Uint8List.fromList(img.encodePng(img.Image(width: width, height: 40))),
    'png',
  ),
  name: 'meme$width',
);

void main() {
  testWidgets('bad templates, proposals, apply and remove', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final access = MemeLibraryAccess(MemeLibraryRepository.memory());
    MemeLibraryAccess.use(access);
    final bad = _template(80);
    final good = _template(81);
    final proposed = _template(82);
    const extra = MemeTextBox(left: 0.1, top: 0.4, right: 0.6, bottom: 0.6);
    final proposal = MemeBoxProposal(
      boxes: [MemeTextBox.classic.first, extra],
      count: 3,
      lastAt: DateTime.utc(2026),
    );
    await tester.runAsync(
      () => access.update((library) {
        final (lib, set) = library.createSet('Klassiker');
        return lib.addToSet(set.id, [bad, good, proposed]).withFeedback({
          bad.id: MemeTemplateFeedback(
            good: 1,
            bad: 4,
            lastAt: DateTime.utc(2026),
          ),
          good.id: MemeTemplateFeedback(good: 3, lastAt: DateTime.utc(2026)),
          proposed.id: MemeTemplateFeedback(proposals: [proposal]),
        });
      }),
    );
    await tester.pumpWidget(const MaterialApp(home: MemeFeedbackPage()));
    await tester.pumpAndSettle();

    // Bad templates by default: only the one with bad verdicts.
    expect(find.byKey(ValueKey('meme-feedback-${bad.id}')), findsOneWidget);
    expect(find.byKey(ValueKey('meme-feedback-${good.id}')), findsNothing);
    expect(find.text('4 schlecht'), findsOneWidget);
    expect(find.text('80 % schlecht'), findsOneWidget);

    // Proposals: take one.
    await tester.tap(
      find.byKey(const ValueKey('meme-feedback-filter-proposals')),
    );
    await tester.pumpAndSettle();
    expect(find.text('3 Spieler schlagen 2 Felder vor'), findsOneWidget);
    await tester.tap(find.text('Übernehmen'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    final library = access.library.value!;
    expect(library.images[proposed.id]!.boxes, proposal.boxes);
    expect(library.feedback.containsKey(proposed.id), isFalse);

    // Everything, select two and remove them from every set.
    await tester.tap(find.byKey(const ValueKey('meme-feedback-filter-all')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('meme-feedback-select-${bad.id}')));
    await tester.tap(find.byKey(ValueKey('meme-feedback-select-${good.id}')));
    await tester.pumpAndSettle();
    expect(find.text('2 ausgewählt'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('meme-feedback-remove-selected')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('meme-feedback-remove-confirm')),
    );
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    final after = access.library.value!;
    expect(after.sets.values.single.imageIds, [proposed.id]);
    expect(after.feedback, isEmpty);
    expect(find.text('Hier ist gerade nichts zu tun.'), findsOneWidget);
  });
}
