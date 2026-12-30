/// Pictures of a long page exist only near the visible part (#216).
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/presentation/common/near_screen.dart';

Widget _tile(int index) => SizedBox(
  height: 300,
  child: NearScreen(
    builder: (context) =>
        SizedBox.expand(key: ValueKey('picture-$index'), child: const Text('')),
  ),
);

Finder _picture(int index) => find.byKey(ValueKey('picture-$index'));

void main() {
  testWidgets('only what is close to the screen is built, sizes stay', (
    tester,
  ) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ListView(
          controller: controller,
          // One child with everything in it, like a page of results.
          children: [
            Column(children: [for (var i = 0; i < 20; i++) _tile(i)]),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    // 600 high, plus half a screen (the longest side is 800) ahead.
    expect(_picture(0), findsOneWidget);
    expect(_picture(3), findsOneWidget);
    expect(_picture(4), findsNothing);
    expect(controller.position.maxScrollExtent, 20 * 300 - 600);

    controller.jumpTo(3000);
    await tester.pumpAndSettle();
    expect(_picture(0), findsNothing);
    expect(_picture(10), findsOneWidget);
    expect(controller.position.maxScrollExtent, 20 * 300 - 600);
  });

  testWidgets('a place that moves up without scrolling appears', (
    tester,
  ) async {
    Widget page(double above) => Directionality(
      textDirection: TextDirection.ltr,
      child: SingleChildScrollView(
        child: Column(
          children: [
            SizedBox(height: above),
            _tile(0),
          ],
        ),
      ),
    );
    await tester.pumpWidget(page(3000));
    await tester.pumpAndSettle();
    expect(_picture(0), findsNothing);
    await tester.pumpWidget(page(100));
    await tester.pumpAndSettle();
    expect(_picture(0), findsOneWidget);
  });

  testWidgets('without a scroll view it is there in the first frame', (
    tester,
  ) async {
    await tester.pumpWidget(
      Directionality(textDirection: TextDirection.ltr, child: _tile(0)),
    );
    expect(_picture(0), findsOneWidget);
  });
}
