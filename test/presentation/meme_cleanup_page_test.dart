/// The clean up page (#196): swipes, buttons, keys, summary, leaving.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/core/data/meme_library_repository.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/memes/meme_box_editor.dart';
import 'package:quizmo/presentation/memes/meme_cleanup_page.dart';
import 'package:quizmo/presentation/memes/meme_library_access.dart';

MemeImage _template(int width) => MemeImage(
  asset: MediaAsset.upload(
    Uint8List.fromList(img.encodePng(img.Image(width: width, height: 60))),
    'png',
  ),
  name: 'meme$width',
);

Finder _key(String name) => find.byKey(ValueKey('meme-cleanup-$name'));

void main() {
  late MemeLibraryAccess access;
  late List<MemeImage> templates;

  Future<void> open(
    WidgetTester tester, {
    bool reduced = false,
    double textScale = 1,
  }) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    access = MemeLibraryAccess(MemeLibraryRepository.memory());
    MemeLibraryAccess.use(access);
    templates = [for (var i = 0; i < 4; i++) _template(80 + i)];
    await tester.runAsync(
      () => access.update((library) {
        final (lib, set) = library.createSet('Klassiker');
        return lib.addToSet(set.id, templates).withFeedback({
          templates[2].id: MemeTemplateFeedback(
            good: 1,
            bad: 4,
            lastAt: DateTime.utc(2026),
          ),
        });
      }),
    );
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: reduced,
            textScaler: TextScaler.linear(textScale),
          ),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const MemeCleanupPage(),
                ),
              ),
              child: const Text('öffnen'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('öffnen'));
    await tester.pumpAndSettle();
  }

  testWidgets('swipe, undo, keys and apply', (tester) async {
    await open(tester);
    // The badly rated one comes first.
    Finder card(int index) => _key('card-${templates[index].id}');
    expect(card(2), findsOneWidget);
    expect(find.text('4 schlecht'), findsOneWidget);

    // A short drag snaps back, a long one to the left deletes.
    await tester.drag(card(2), const Offset(-40, 0));
    await tester.pumpAndSettle();
    expect(card(2), findsOneWidget);
    await tester.drag(card(2), const Offset(-200, 0));
    await tester.pumpAndSettle();
    expect(card(0), findsOneWidget);
    await tester.tap(_key('undo'));
    await tester.pumpAndSettle();
    expect(card(2), findsOneWidget);
    await tester.tap(_key('remove'));
    await tester.pumpAndSettle();

    // Keys: right keeps, down puts off.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(card(1), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(card(3), findsOneWidget);

    // Nothing is written before the summary is applied.
    expect(access.library.value!.sets.values.single.imageIds, hasLength(4));
    await tester.tap(_key('finish'));
    await tester.pumpAndSettle();
    expect(find.text('1 behalten'), findsOneWidget);
    expect(find.text('1 löschen'), findsOneWidget);
    await tester.tap(_key('apply'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(find.byType(MemeCleanupPage), findsNothing);
    final library = access.library.value!;
    expect(library.images.containsKey(templates[2].id), isFalse);
    expect(library.sets.values.single.imageIds, [
      templates[0].id,
      templates[1].id,
      templates[3].id,
    ]);
    expect(library.feedback[templates[0].id]!.needsReview, isFalse);
  });

  testWidgets('edited boxes are saved with the template', (tester) async {
    await open(tester, reduced: true);
    await tester.tap(_key('edit'));
    await tester.pumpAndSettle();
    expect(find.byType(MemeBoxEditorPage), findsOneWidget);
    // Draws a box in the middle of the picture.
    final picture = tester.getRect(
      find.bySemanticsLabel(RegExp('^meme82')).first,
    );
    await tester.dragFrom(
      picture.topLeft + picture.size.center(Offset.zero) * 0.5,
      Offset(picture.width * 0.4, picture.height * 0.4),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('meme-box-save')));
    await tester.pumpAndSettle();
    expect(find.text('Textfelder geändert'), findsOneWidget);
    await tester.tap(_key('keep'));
    await tester.pumpAndSettle();
    await tester.tap(_key('finish'));
    await tester.pumpAndSettle();
    await tester.tap(_key('apply'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(access.library.value!.images[templates[2].id]!.boxes, hasLength(1));
  });

  testWidgets('leaving with decisions asks first', (tester) async {
    await open(tester, textScale: 1.5);
    expect(tester.takeException(), isNull);
    await tester.tap(_key('remove'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Aufräumen verwerfen?'), findsOneWidget);
    await tester.tap(_key('discard'));
    await tester.pumpAndSettle();
    expect(find.byType(MemeCleanupPage), findsNothing);
    expect(access.library.value!.images, hasLength(4));
  });
}
