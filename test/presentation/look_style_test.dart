/// One set of styles for every mode (#149): the host sets the session's
/// style, the TV follows it, each device may pick its own.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/common/quiz_design_theme.dart';
import 'package:quizmo/presentation/common/quizmo_theme.dart';
import 'package:quizmo/presentation/memes/meme_look.dart';
import 'package:quizmo/presentation/memes/skins/circus_skin.dart';
import 'package:quizmo/presentation/settings/look_style_settings.dart';

void main() {
  tearDown(() => LookStyleSettings.useSettings(LookStyleSettings()));

  test('the host sets the style of a quiz and of a party', () async {
    final engine = QuizEngineBloc();
    addTearDown(engine.close);
    expect(engine.state.game.sessionStyle, LookStyle.circus);
    engine.add(const SetLookStyleEvent(LookStyle.arcade));
    await pumpEventQueue();
    final game = engine.state.game;
    expect(game.lookStyle, LookStyle.arcade);
    expect(game.sessionStyle, LookStyle.arcade);
    // Public for guests and kept by a save.
    expect(game.redactedForPlayers().lookStyle, LookStyle.arcade);
    expect(GameState.fromJson(game.toJson()).lookStyle, LookStyle.arcade);
    expect(
      GameState.fromJson(const GameState().toJson()).lookStyle,
      LookStyle.circus,
    );

    final party = QuizEngineBloc(
      meme: MemeState.start(
        const MemeFormat(
          sets: [MemeSetRef(id: 's', versionId: 'v', name: 's')],
        ),
        const [],
      ),
    );
    addTearDown(party.close);
    party.add(const SetLookStyleEvent(LookStyle.circus));
    await pumpEventQueue();
    expect(party.state.game.meme!.style, LookStyle.circus);
    expect(party.state.game.sessionStyle, LookStyle.circus);
  });

  Future<BuildContext> pumpTheme(
    WidgetTester tester,
    GameState game, {
    required bool followDevice,
  }) async {
    late BuildContext inner;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildQuizmoTheme(Brightness.dark),
        home: QuizDesignTheme.of(
          game,
          followDevice: followDevice,
          child: Builder(
            builder: (context) {
              inner = context;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    return inner;
  }

  testWidgets('a quiz in the circus keeps the app theme', (tester) async {
    LookStyleSettings.useSettings(LookStyleSettings(fixed: true));
    final context = await pumpTheme(
      tester,
      const GameState(),
      followDevice: true,
    );
    expect(MemeLook.active(context), isFalse);
    expect(QuizDesignTheme.themedOf(context), isFalse);
  });

  testWidgets('the host\'s style reaches the players and the TV', (
    tester,
  ) async {
    LookStyleSettings.useSettings(LookStyleSettings(fixed: true));
    const game = GameState(lookStyle: LookStyle.newspaper);
    var context = await pumpTheme(tester, game, followDevice: true);
    expect(memeSkinOf(context).style, LookStyle.newspaper);
    expect(QuizDesignTheme.themedOf(context), isTrue);
    context = await pumpTheme(tester, game, followDevice: false);
    expect(memeSkinOf(context).style, LookStyle.newspaper);
  });

  testWidgets('a device\'s own style wins on the device, never on the TV', (
    tester,
  ) async {
    final settings = LookStyleSettings(initial: LookStyle.vhs);
    LookStyleSettings.useSettings(settings);
    const game = GameState(lookStyle: LookStyle.newspaper);
    var context = await pumpTheme(tester, game, followDevice: true);
    expect(memeSkinOf(context).style, LookStyle.vhs);
    context = await pumpTheme(tester, game, followDevice: false);
    expect(memeSkinOf(context).style, LookStyle.newspaper);
    // Back to the circus on the device: the plain app theme.
    settings.choice.value = LookStyle.circus;
    await tester.pump();
    context = await pumpTheme(tester, game, followDevice: true);
    expect(MemeLook.active(context), isFalse);
  });

  testWidgets('a party in the circus gets the circus skin', (tester) async {
    LookStyleSettings.useSettings(LookStyleSettings(fixed: true));
    final game = GameState(
      meme: MemeState.start(
        const MemeFormat(
          sets: [MemeSetRef(id: 's', versionId: 'v', name: 's')],
        ),
        const [],
      ).copyWith(style: LookStyle.circus),
    );
    final context = await pumpTheme(tester, game, followDevice: true);
    expect(memeSkinOf(context), isA<CircusSkin>());
    expect(
      Theme.of(context).colorScheme.primary,
      quizmoScheme(Theme.of(context).brightness).primary,
    );
  });
}
