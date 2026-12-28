/// The shares of the meme sets (#164) in the editor and the host menu.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/memes/meme_set_shares.dart';

void main() {
  const sets = <MemeShareSet>[
    (id: 'a', name: 'Klassiker', count: 900, elsewhere: 0),
    (id: 'b', name: 'Freunde', count: 100, elsewhere: 12),
  ];

  Future<void> pump(WidgetTester tester, Widget child, double width) async {
    tester.view.physicalSize = Size(width, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    );
  }

  String percent(WidgetTester tester, String id) =>
      tester.widget<Text>(find.byKey(ValueKey('meme-share-percent-$id'))).data!;

  for (final width in [340.0, 900.0]) {
    testWidgets('sliders set own shares at $width', (tester) async {
      var weights = const <String, int>{};
      await pump(
        tester,
        StatefulBuilder(
          builder: (context, setState) => MemeSharesEditor(
            sets: sets,
            weights: weights,
            onChanged: (next) => setState(() => weights = next),
          ),
        ),
        width,
      );
      expect(percent(tester, 'a'), '90 %');
      expect(find.textContaining('12 weitere zählen'), findsOneWidget);
      // Own shares start where the sizes are.
      await tester.tap(find.text('Eigene Anteile'));
      await tester.pumpAndSettle();
      expect(weights, {'a': 90, 'b': 10});
      final slider = tester.widget<Slider>(
        find.byKey(const ValueKey('meme-share-b')),
      );
      slider.onChanged!(90);
      await tester.pumpAndSettle();
      expect(percent(tester, 'b'), '50 %');
      expect(find.textContaining('im Schnitt eine von 2'), findsWidgets);
      tester
          .widget<Slider>(find.byKey(const ValueKey('meme-share-a')))
          .onChanged!(0);
      await tester.pumpAndSettle();
      expect(percent(tester, 'a'), '0 %');
      expect(find.textContaining('wird nie gezogen'), findsOneWidget);
      // The last set with a share cannot go to 0.
      tester
          .widget<Slider>(find.byKey(const ValueKey('meme-share-b')))
          .onChanged!(0);
      expect(weights['b'], 90);
      await tester.tap(find.text('Nach Größe'));
      await tester.pumpAndSettle();
      expect(weights, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the host changes the session and goes back', (tester) async {
    final engine = QuizEngineBloc(
      meme: MemeState.start(
        const MemeFormat(
          sets: [
            MemeSetRef(id: 'a', versionId: 'v', name: 'Klassiker'),
            MemeSetRef(id: 'b', versionId: 'v', name: 'Freunde'),
          ],
        ),
        const [],
        setSizes: const {'a': 900, 'b': 100},
      ),
    );
    addTearDown(engine.close);
    await pump(
      tester,
      BlocBuilder<QuizEngineBloc, QuizEngineState>(
        bloc: engine,
        builder: (context, state) =>
            MemeSessionShares(meme: state.game.meme!, engine: engine),
      ),
      800,
    );
    expect(find.text('90 %'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('meme-shares-edit')));
    await tester.pumpAndSettle();
    tester
        .widget<Slider>(find.byKey(const ValueKey('meme-share-b')))
        .onChanged!(90);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('meme-shares-apply')));
    await tester.pumpAndSettle();
    expect(engine.state.game.meme!.weights, {'a': 90, 'b': 90});
    expect(find.text('50 % (im Quiz 90 %)'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('meme-shares-restore')));
    await tester.pumpAndSettle();
    expect(engine.state.game.meme!.weights, isEmpty);
  });
}
