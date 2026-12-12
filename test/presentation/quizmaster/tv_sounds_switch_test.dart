/// The host switch "TV-Töne" in the shared players section.
library;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/app.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:quizmo/presentation/quizmaster/social_host_controls.dart';

void main() {
  testWidgets('switches the TV sounds off and on', (tester) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final engine = QuizEngineBloc(
      questionBank: const [
        TrueFalseQuestion(id: 'q', prompt: 'q', correctAnswer: true),
      ],
    );
    addTearDown(engine.close);
    await tester.pumpWidget(
      MaterialApp(
        theme: QuizmoApp.buildTheme(Brightness.light),
        localizationsDelegates: const [AppLocalizations.delegate],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: BlocBuilder<QuizEngineBloc, QuizEngineState>(
              bloc: engine,
              builder: (context, state) =>
                  SocialHostControls(game: state.game, engine: engine),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('social-host-controls')));
    await tester.pumpAndSettle();

    final tile = find.byKey(const ValueKey('tv-sounds'));
    expect(
      find.descendant(of: tile, matching: find.text('TV sounds')),
      findsOneWidget,
    );
    expect(
      find.text(
        'Short sounds on the TV at question start, countdown, reveal, '
        'buzzer and winner.',
      ),
      findsOneWidget,
    );
    const german = AppLocalizations(Locale('de'));
    expect(german.text('TV-Töne'), 'TV-Töne');
    expect(
      german.text(
        'Kurze Töne auf dem TV bei Fragestart, Countdown, Auflösung, '
        'Buzzer und Sieg.',
      ),
      startsWith('Kurze Töne auf dem TV'),
    );
    expect(tester.widget<SwitchListTile>(tile).value, isTrue);

    await tester.ensureVisible(tile);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(engine.state.game.tvSounds, isFalse);
    expect(tester.widget<SwitchListTile>(tile).value, isFalse);

    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(engine.state.game.tvSounds, isTrue);
  });
}
