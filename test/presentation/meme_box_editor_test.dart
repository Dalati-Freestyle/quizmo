/// Text box editor of meme templates (#116): boxes follow the pointer,
/// the corner resizes, a box can get a white background.
library;

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/presentation/memes/meme_view.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:quizmo/presentation/memes/meme_box_editor.dart';

void main() {
  // Loaded once for real: a font that arrives during a test asks for another
  // frame after its end.
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ensureMemeFonts);

  final image = MemeImage(
    asset: MediaAsset.upload(
      Uint8List.fromList(img.encodePng(img.Image(width: 400, height: 400))),
      'png',
    ),
    name: 'grid',
    boxes: const [MemeTextBox(left: 0, top: 0.3, right: 0.5, bottom: 0.5)],
  );

  Future<MemeImage?> edit(
    WidgetTester tester,
    Future<void> Function() actions,
  ) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    MemeImage? result;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await Navigator.of(context)
                .push<MemeImage>(
                  MaterialPageRoute(
                    builder: (_) => MemeBoxEditorPage(image: image),
                  ),
                ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await actions();
    await tester.tap(find.byKey(const ValueKey('meme-box-save')));
    await tester.pumpAndSettle();
    return result;
  }

  testWidgets('a box follows the pointer and the corner resizes it', (
    tester,
  ) async {
    late Size picture;
    final result = await edit(tester, () async {
      final box = find.byKey(const ValueKey('meme-box-0'));
      picture = tester.getSize(box) * 2;
      // Moving by 10 % of the picture width, from the first pixel on.
      await tester.dragFrom(
        tester.getCenter(box),
        Offset(picture.width / 10, 0),
        touchSlopX: 0,
      );
      await tester.pumpAndSettle();
      // The selected box shows its corner; dragging it makes the box larger.
      final corner = tester.getBottomRight(box) - const Offset(6, 6);
      // The picture is square: its height equals its width.
      await tester.dragFrom(corner, Offset(0, picture.width / 10));
      await tester.pumpAndSettle();
    });
    final box = result!.boxes.single;
    expect(box.left, closeTo(0.1, 0.02));
    expect(box.width, closeTo(0.5, 0.02));
    expect(box.height, closeTo(0.3, 0.03));
  });

  testWidgets('on a phone dragging on the picture never scrolls the page', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        home: MemeBoxEditorPage(image: image),
      ),
    );
    await tester.pumpAndSettle();
    final page = tester.state<ScrollableState>(find.byType(Scrollable).first);
    expect(page.position.maxScrollExtent, greaterThan(0));
    final box = find.byKey(const ValueKey('meme-box-0'));
    Future<void> touchDrag(Offset from, Offset by) async {
      final finger = await tester.startGesture(from);
      for (var step = 0; step < 10; step++) {
        await finger.moveBy(by / 10);
        await tester.pump(const Duration(milliseconds: 16));
      }
      await finger.up();
      await tester.pumpAndSettle();
      expect(page.position.pixels, 0);
    }

    final before = tester.getRect(box);
    // Moving, resizing at the corner, drawing a new box.
    await touchDrag(tester.getCenter(box), const Offset(0, 30));
    expect(tester.getRect(box).top, closeTo(before.top + 30, 1));
    await touchDrag(
      tester.getBottomRight(box) - const Offset(6, 6),
      const Offset(0, -25),
    );
    expect(tester.getRect(box).height, closeTo(before.height - 25, 1));
    await touchDrag(
      tester.getBottomRight(box) + const Offset(10, 60),
      const Offset(40, -50),
    );
    expect(find.byKey(const ValueKey('meme-box-1')), findsOneWidget);
    // Beside the picture the page scrolls as before.
    await tester.drag(
      find.textContaining('corner').first,
      const Offset(0, -60),
    );
    await tester.pumpAndSettle();
    expect(page.position.pixels, greaterThan(0));
  });

  testWidgets('a box can get a white background and another font', (
    tester,
  ) async {
    final result = await edit(tester, () async {
      await tester.tap(find.text('Text box 1'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('meme-box-white')));
      await tester.tap(find.byKey(const ValueKey('meme-box-white')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('meme-font-impact')),
      );
      await tester.tap(find.byKey(const ValueKey('meme-font-impact')));
      await tester.pumpAndSettle();
    });
    expect(result!.boxes.single.whiteBackground, isTrue);
    expect(result.boxes.single.font, MemeFont.impact);
    expect(result.boxes.single.style, MemeTextStyle.plainDark);
  });
}
