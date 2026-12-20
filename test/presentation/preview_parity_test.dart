/// The quiz preview must show exactly what a real game shows: the same
/// player view (incl. final page and protocol download) and the same admin
/// sections. These tests guard the shared widgets against drifting apart.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/quiz_client.dart';
import 'package:quizmo/core/simulation/preview_session.dart';
import 'package:quizmo/presentation/common/media_playback.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:quizmo/presentation/player/poker_category_view.dart';
import 'package:quizmo/presentation/player/player_final_page.dart';
import 'package:quizmo/presentation/player/player_page.dart';
import 'package:quizmo/presentation/player/player_session_cubit.dart';
import 'package:quizmo/presentation/quizmaster/game_sections.dart';
import 'package:quizmo/presentation/quizmaster/layout/dashboard_layout.dart';
import 'package:quizmo/presentation/spectator/spectator_session_cubit.dart';
import 'package:quizmo/presentation/spectator/tv_category_stage.dart';
import 'package:quizmo/presentation/spectator/tv_page.dart';

import '../core/simulation/preview_session_test.dart' show simulationQuiz;

const _questions = [
  TrueFalseQuestion(id: 'q1', prompt: 'One?', correctAnswer: true),
  TrueFalseQuestion(id: 'q2', prompt: 'Two?', correctAnswer: true),
];

void main() {
  testWidgets(
    'an early end shows the final page with download in the preview player',
    (tester) async {
      final session = PreviewSession(simulationQuiz(questions: _questions));
      addTearDown(session.close);
      final id = session.addParticipant(name: 'Manual');
      await tester.runAsync(session.flush);
      final player = PlayerSessionCubit.local(
        playerId: id,
        initialGame: session.guestGame,
        snapshots: session.guestSnapshots,
        send: session.send,
        now: () => session.clock.nowMicros,
      );
      addTearDown(player.close);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [AppLocalizations.delegate],
          home: Scaffold(
            body: BlocProvider.value(
              value: player,
              child: const LocalPlayerBoard(),
            ),
          ),
        ),
      );
      session.send(const StartGameEvent());
      session.send(const StartRoundEvent('q1'));
      session.send(const FinishQuizEvent(early: true));
      await tester.runAsync(session.flush);
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(session.guestGame.protocol, isNotNull);
      expect(find.byType(PlayerFinalPage), findsOneWidget);
      // The placement pop-up fades out by itself, as on a real device.
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'the category phase shows the slide of the category on player and TV',
    (tester) async {
      final picture = ImageAttachment(
        asset: MediaAsset.upload(
          Uint8List.fromList(
            utf8.encode(
              '<svg xmlns="http://www.w3.org/2000/svg"><rect width="10" height="10"/></svg>',
            ),
          ),
          'svg',
        ),
      );
      final quiz = Quiz(
        id: 'poker-cats',
        name: 'Poker',
        description: 'Kategorien',
        category: 'Tests',
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
        teams: const [Team(id: 't', name: 'T')],
        format: const PokerFormat(startingChips: 10),
        questions: const [
          TrueFalseQuestion(
            id: 'q1',
            prompt: 'One?',
            category: 'Deutschland',
            correctAnswer: true,
          ),
        ],
        slides: [
          InfoSlide(
            id: 's1',
            title: 'Deutschland',
            category: 'Deutschland',
            media: [picture],
          ),
        ],
      );
      final session = PreviewSession(quiz);
      addTearDown(session.close);
      final id = session.addParticipant(name: 'Manual', teamId: 't');
      await tester.runAsync(session.flush);
      final player = PlayerSessionCubit.local(
        playerId: id,
        initialGame: session.guestGame,
        snapshots: session.guestSnapshots,
        send: session.send,
        now: () => session.clock.nowMicros,
      );
      addTearDown(player.close);
      tester.view.physicalSize = const Size(1920, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [AppLocalizations.delegate],
          home: Scaffold(
            body: BlocProvider.value(
              value: player,
              child: const LocalPlayerBoard(),
            ),
          ),
        ),
      );
      session.send(const StartGameEvent());
      session.send(const SetCategorySlidesEvent(true));
      session.send(const StartRoundEvent('q1'));
      await tester.runAsync(session.flush);
      await tester.pump();
      await tester.pump();
      expect(find.byType(PokerCategoryView), findsOneWidget);
      expect(find.byKey(const ValueKey('category-slide-s1')), findsOneWidget);
      // The stake is asked before the question is known.
      expect(find.byType(PokerWagerView), findsOneWidget);
      expect(find.text('One?'), findsNothing);

      // The TV renders the same guest snapshot.
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [AppLocalizations.delegate],
          home: Scaffold(
            body: StillMedia(
              child: TvScreen(
                state: SpectatorSessionState(
                  status: QuizClientStatus.connected,
                  game: session.guestGame,
                ),
                joinUri: Uri.parse('http://localhost:8080'),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(TvCategoryStage), findsOneWidget);
      expect(find.byKey(const ValueKey('category-media-s1')), findsOneWidget);
    },
  );

  test('preview and dashboard never build game panels on their own', () {
    for (final path in [
      'lib/presentation/quizmaster/preview/quiz_preview_page.dart',
      'lib/presentation/quizmaster/host_dashboard_page.dart',
    ]) {
      final source = File(path).readAsStringSync();
      expect(source, contains('buildGameSections('), reason: path);
      for (final panel in [
        'LiveRoundPanel(',
        'QuestionBankPanel(',
        'JeopardyBoardPanel(',
        'PlayersPanel(',
        'ScoreboardView(',
        'CorrectionHistoryPanel(',
      ]) {
        expect(
          source,
          isNot(contains(panel)),
          reason: '$path must use buildGameSections instead of $panel',
        );
      }
    }
    final preview = File(
      'lib/presentation/quizmaster/preview/quiz_preview_page.dart',
    ).readAsStringSync();
    expect(preview, contains('TvCanvas('));
    expect(preview, contains('LocalPlayerBoard('));
  });

  testWidgets('the preview and the dashboard share every game section', (
    tester,
  ) async {
    final engine = QuizEngineBloc(questionBank: _questions);
    addTearDown(engine.close);
    late Map<DashboardSection, Widget> sections;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        home: Builder(
          builder: (context) {
            sections = buildGameSections(
              context,
              engine: engine,
              engineState: engine.state,
              quizName: 'Quiz',
            );
            return const SizedBox();
          },
        ),
      ),
    );
    expect(
      sections.keys,
      containsAll(<DashboardSection>{
        DashboardSection.startQuiz,
        DashboardSection.liveRound,
        DashboardSection.questions,
        DashboardSection.scoreboard,
        DashboardSection.corrections,
        DashboardSection.players,
      }),
    );
  });

  testWidgets('team administration and team policy live in the shared '
      'players section (#78, #79)', (tester) async {
    final engine = QuizEngineBloc(
      questionBank: _questions,
      teams: const {
        'a': Team(id: 'a', name: 'Alpha'),
        'b': Team(id: 'b', name: 'Beta'),
      },
      mode: const TeamMode(),
    );
    addTearDown(engine.close);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BlocBuilder<QuizEngineBloc, QuizEngineState>(
            bloc: engine,
            builder: (context, state) => SingleChildScrollView(
              child: buildGameSections(
                context,
                engine: engine,
                engineState: state,
                quizName: 'Quiz',
              )[DashboardSection.players]!,
            ),
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('allow-team-rename')), findsOneWidget);
    expect(find.byKey(const ValueKey('allow-team-creation')), findsOneWidget);
    expect(find.byKey(const ValueKey('team-admin')), findsOneWidget);
    // Reactions and chat (#106, #112) are controlled in the same section.
    expect(find.byKey(const ValueKey('social-host-controls')), findsOneWidget);

    // Create a team through the dialog.
    await tester.tap(find.byKey(const ValueKey('create-team')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('display-name-field')),
      '  Gamma ',
    );
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(
      engine.state.game.teams.values.map((t) => t.name),
      contains('Gamma'),
    );

    // Merge Alpha into Beta, keeping only Beta's points.
    await tester.tap(find.byKey(const ValueKey('team-menu-a')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mit anderem Team zusammenlegen'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('merge-target')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Beta').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('merge-keep')));
    await tester.tap(find.byKey(const ValueKey('merge-confirm')));
    await tester.pumpAndSettle();
    expect(engine.state.game.teams.keys, isNot(contains('a')));
    expect(find.byKey(const ValueKey('team-row-a')), findsNothing);

    // "Rückgängig" brings the merged team back (#79).
    await tester.tap(find.byKey(const ValueKey('roster-undo-button')));
    await tester.pumpAndSettle();
    expect(engine.state.game.teams.keys, contains('a'));
    expect(find.byKey(const ValueKey('team-row-a')), findsOneWidget);
    expect(find.byKey(const ValueKey('roster-undo')), findsNothing);

    // Switch renaming off.
    await tester.tap(find.byKey(const ValueKey('allow-team-rename')));
    await tester.pumpAndSettle();
    expect(engine.state.game.allowTeamRename, isFalse);
  });
}
