/// The host sets rounds, times, rerolls and extra texts of the running
/// Meme-Party in the host menu (#160).
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/app.dart';
import 'package:quizmo/presentation/memes/meme_host.dart';

void main() {
  testWidgets('the host menu changes the settings of the session', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const format = MemeFormat(
      sets: [MemeSetRef(id: 'set', versionId: 'v1', name: 'classic')],
    );
    final engine = QuizEngineBloc(meme: MemeState.start(format, const []));
    addTearDown(engine.close);
    await tester.pumpWidget(
      MaterialApp(
        theme: QuizmoApp.buildTheme(Brightness.dark),
        home: Scaffold(
          body: BlocBuilder<QuizEngineBloc, QuizEngineState>(
            bloc: engine,
            builder: (context, state) => SingleChildScrollView(
              child: MemeHostSettings(game: state.game, engine: engine),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('meme-round-settings')), findsOneWidget);

    Future<void> enter(String key, int value, String text) async {
      final field = find.byKey(ValueKey('meme-setting-$key-$value'));
      await tester.ensureVisible(field);
      await tester.enterText(field, text);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }

    await enter('rounds', format.rounds, '8');
    await enter('write', format.writeSeconds, '45');
    await enter('vote', format.voteSeconds, '0');
    await enter('rerolls', format.rerolls, '3');
    await enter('extras', format.extraTexts, '1');
    final meme = engine.state.game.meme!;
    expect(meme.rounds, 8);
    expect(meme.writeSeconds, 45);
    expect(meme.voteSeconds, 0);
    expect(meme.rerolls, 3);
    expect(meme.extraTexts, 1);
    // The fields show the new values.
    expect(find.byKey(const ValueKey('meme-setting-rounds-8')), findsOneWidget);

    // A value out of range changes nothing.
    await enter('rounds', 8, '99');
    expect(engine.state.game.meme!.rounds, 8);
  });
}
