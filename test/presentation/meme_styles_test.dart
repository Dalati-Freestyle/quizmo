/// The styles of the Meme-Party (#116): every one draws a whole round on
/// the phone and the TV, and all of its motion comes to an end.
library;

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/core/data/meme_library_repository.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/simulation/preview_session.dart';
import 'package:quizmo/presentation/app.dart';
import 'package:quizmo/presentation/common/quizmo_theme.dart';
import 'package:quizmo/presentation/memes/meme_host.dart';
import 'package:quizmo/presentation/memes/meme_library_access.dart';
import 'package:quizmo/presentation/memes/meme_look.dart';
import 'package:quizmo/presentation/memes/meme_view.dart';
import 'package:quizmo/presentation/player/player_page.dart';
import 'package:quizmo/presentation/player/player_session_cubit.dart';
import 'package:quizmo/presentation/quizmaster/game_sections.dart';
import 'package:quizmo/presentation/quizmaster/layout/dashboard_layout.dart';
import 'package:quizmo/presentation/spectator/tv_canvas.dart';

MemeImage _template(int n) {
  final image = img.Image(width: 16, height: 12 + n);
  return MemeImage(
    asset: MediaAsset.upload(Uint8List.fromList(img.encodePng(image)), 'png'),
    name: 'meme$n',
  );
}

void main() {
  test('every style has a skin, a name and its own accent', () {
    final accents = <Color>{};
    for (final style in LookStyle.values) {
      final skin = memeSkinFor(style);
      expect(skin.style, style);
      expect(skin.label, isNotEmpty);
      for (final brightness in Brightness.values) {
        final theme = memeLookTheme(brightness, style: style);
        expect(theme.extension<QuizmoColors>()!.decorated, isFalse);
        // Only the circus lights in marquee gold (#149).
        if (style != LookStyle.circus) {
          expect(theme.colorScheme.primary, isNot(kQuizmoSeed));
        }
        if (skin.fixedBrightness case final fixed?) {
          expect(theme.brightness, fixed);
        }
      }
      accents.add(
        memeLookTheme(Brightness.dark, style: style).colorScheme.primary,
      );
    }
    expect(accents, hasLength(LookStyle.values.length));
    // The quiz design still wins over a style.
    final designed = memeLookTheme(
      Brightness.dark,
      style: LookStyle.arcade,
      design: const QuizDesign(accentColor: 0x2E7D32),
    );
    expect(designed.colorScheme.primary, const Color(0xFF2E7D32));
  });

  for (final style in LookStyle.values) {
    testWidgets('a round in the ${style.name} style', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late MemeLibrary library;
      late Quiz quiz;
      await tester.runAsync(() async {
        final access = MemeLibraryAccess(MemeLibraryRepository.memory());
        MemeLibraryAccess.use(access);
        var (lib, created) = const MemeLibrary().createSet('classic');
        lib = lib.addToSet(created.id, [
          for (var i = 0; i < 6; i++) _template(i),
        ]);
        library = await access.update((_) => lib);
        quiz = Quiz(
          id: 'memes',
          name: 'Memes',
          description: 'd',
          category: 'c',
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
          format: MemeFormat(
            sets: [library.sets[created.id]!.ref],
            rounds: 2,
            writeSeconds: 90,
            voteSeconds: 30,
          ),
        );
      });
      final session = PreviewSession(quiz, meme: memeStateFor(quiz, library));
      addTearDown(session.close);
      final ids = [
        for (final name in ['Anna', 'Ben', 'Cara', 'Deniz'])
          session.addParticipant(name: name),
      ];
      await tester.runAsync(session.flush);
      session.send(SetMemeStyleEvent(style));
      session.send(const StartGameEvent());
      session.send(const StartMemeRoundEvent());
      await tester.runAsync(session.flush);

      final cubits = <PlayerSessionCubit>[];
      Widget player(String id) {
        final cubit = PlayerSessionCubit.local(
          playerId: id,
          initialGame: session.guestGameFor(id),
          snapshots: session.guestSnapshotsFor(id),
          send: session.send,
          now: () => session.clock.nowMicros,
        );
        cubits.add(cubit);
        return Scaffold(
          body: SafeArea(
            child: BlocProvider.value(
              value: cubit,
              child: const LocalPlayerBoard(),
            ),
          ),
        );
      }

      addTearDown(() async {
        for (final cubit in cubits) {
          await cubit.close();
        }
      });
      Widget tv() => Scaffold(body: TvCanvas(game: session.guestGame));
      Widget host() => MemeLook(
        style: style,
        child: Scaffold(
          body: Builder(
            builder: (context) {
              final sections = buildGameSections(
                context,
                engine: session.engine,
                engineState: session.engine.state,
                quizName: quiz.name,
              );
              return ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  sections[DashboardSection.liveRound]!,
                  const SizedBox(height: 16),
                  sections[DashboardSection.questions]!,
                ],
              );
            },
          ),
        ),
      );

      Future<void> show(Widget child) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: QuizmoApp.buildTheme(Brightness.dark),
            home: child,
          ),
        );
        // Arrivals, effects and count-ups all end by themselves.
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final frame = find.byType(MemeFrame);
        if (frame.evaluate().isNotEmpty) {
          expect(memeSkinOf(tester.element(frame.first)).style, style);
        }
      }

      // Captioning: phone, TV and the host with the style picker.
      await show(player(ids[0]));
      await show(tv());
      await show(host());
      expect(
        tester
            .widget<LookStylePreview>(
              find.byKey(ValueKey('meme-style-${style.name}')),
            )
            .selected,
        isTrue,
      );

      MemeEntry entry(String id) => MemeEntry(
        imageId: session.engine.state.game.meme!.assignments[id]!,
        texts: const ['top', 'bottom'],
      );
      for (final id in ids) {
        session.send(SubmitMemeEvent(playerId: id, entry: entry(id)));
      }
      await tester.runAsync(session.flush);
      var meme = session.engine.state.game.meme!;
      expect(meme.phase, MemePhase.voting);

      // The vote: a rating that comes in plays the effect on the TV.
      final voter = ids.firstWhere((id) => id != meme.currentAuthorId);
      await show(player(voter));
      await show(player(meme.currentAuthorId!));
      late StateSetter refresh;
      await show(
        StatefulBuilder(
          builder: (context, setState) {
            refresh = setState;
            return tv();
          },
        ),
      );
      session.send(
        RateMemeEvent(
          playerId: voter,
          votingIndex: meme.votingIndex,
          vote: MemeVote.like,
          buddy: true,
        ),
      );
      await tester.runAsync(session.flush);
      refresh(() {});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();

      while (session.engine.state.game.meme!.phase == MemePhase.voting) {
        meme = session.engine.state.game.meme!;
        session.send(NextMemeEvent(votingIndex: meme.votingIndex));
        await tester.runAsync(session.flush);
      }
      expect(session.engine.state.game.meme!.phase, MemePhase.roundResult);

      // The result with the finale for the best meme.
      await show(tv());
      await show(player(ids[0]));
      await show(host());
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('the host switches the style in the lobby settings', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final engine = QuizEngineBloc(
      meme: MemeState.start(
        const MemeFormat(
          sets: [MemeSetRef(id: 'set', versionId: 'v1', name: 'classic')],
        ),
        const [],
      ),
    );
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
    expect(engine.state.game.meme!.style, LookStyle.standard);
    await tester.tap(find.byKey(const ValueKey('meme-style-arcade')));
    await tester.pumpAndSettle();
    expect(engine.state.game.meme!.style, LookStyle.arcade);
  });
}
