/// What a playthrough of 1.10.0 in the browser turned up: the vote of a
/// creative task, places on the map, the ways back to the main menu and
/// smaller slips on phones and TV.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/protocol/messages.dart';
import 'package:quizmo/presentation/common/buzzer_button.dart';
import 'package:quizmo/presentation/common/location_map.dart';
import 'package:quizmo/presentation/common/tv_instruction.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:quizmo/presentation/l10n/translations.g.dart';
import 'package:quizmo/presentation/player/player_page.dart';
import 'package:quizmo/presentation/player/question_ratings_view.dart';
import 'package:quizmo/presentation/player/questions/new_question_views.dart';
import 'package:quizmo/presentation/player/team_join_view.dart';
import 'package:quizmo/presentation/quizmaster/dashboard_panels.dart';

Widget _app(Widget body, {Locale? locale}) => MaterialApp(
  locale: locale,
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: const [
    AppLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  home: Scaffold(body: body),
);

const _de = Locale('de');

GameState _voting() => const GameState(
  isStarted: true,
  round: RoundState(
    question: CreativeQuestion(
      id: 'q',
      prompt: 'Zeichnet!',
      judging: CreativeJudging.vote,
    ),
    status: RoundStatus.locked,
    startedAtHostMicros: 1,
    gallery: [GalleryEntry(id: 'e', playerId: 'p', text: 'Einhorn')],
  ),
);

const _matching = MatchingQuestion(
  id: 'm',
  prompt: 'Ordne zu',
  leftItems: [AnswerOption(id: 'a', label: 'Mozart')],
  rightItems: [AnswerOption(id: 'x', label: 'Zauberflöte')],
  correctPairs: {'a': 'x'},
);

void main() {
  testWidgets('the host can end the vote of a creative task', (tester) async {
    var revealed = 0;
    await tester.pumpWidget(
      _app(
        SingleChildScrollView(
          child: LiveRoundPanel(
            state: QuizEngineState(game: _voting()),
            onLock: () {},
            onReveal: () => revealed++,
            onNext: () {},
            onEndRound: () {},
            onCloseRound: () {},
            onJudge: (_) {},
          ),
        ),
        locale: _de,
      ),
    );
    await tester.pump();
    // "Runde beenden" means nothing while the vote runs.
    expect(find.text('Runde beenden'), findsNothing);
    await tester.tap(find.text('Abstimmung beenden & auflösen'));
    expect(revealed, 1);
    expect(find.text('Keine Lösung hinterlegt.'), findsNothing);
    expect(find.text('Abstimmung läuft: 0 Stimme(n)'), findsOneWidget);
  });

  test('the TV asks for the vote', () {
    final text = tvInstruction(
      (key, [arguments = const []]) =>
          AppLocalizations.formatMessage(key, arguments),
      _voting(),
    )!.text;
    expect(text, contains('besten fremden Beitrag'));
  });

  testWidgets('the choice of a pair closes with its question', (tester) async {
    Widget view(Widget child) => _app(SingleChildScrollView(child: child));
    Widget matching({required bool enabled}) => view(
      MatchingQuestionView(
        question: _matching,
        enabled: enabled,
        onSubmit: (_) {},
      ),
    );
    for (final next in [matching(enabled: false), view(const Text('Neu'))]) {
      await tester.pumpWidget(matching(enabled: true));
      await tester.tap(find.byType(OutlinedButton));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      await tester.pumpWidget(next);
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('Enter sends an estimation', (tester) async {
    double? sent;
    await tester.pumpWidget(
      _app(
        EstimationQuestionView(
          question: const EstimationQuestion(id: 'e', prompt: '?'),
          enabled: true,
          onSubmit: (value) => sent = value,
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), '300,5');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    expect(sent, 300.5);
  });

  testWidgets('the buzzer keeps its word on one line', (tester) async {
    await tester.pumpWidget(
      _app(
        Center(
          child: SizedBox.square(
            dimension: 260,
            child: BuzzerButton(onPressed: () {}),
          ),
        ),
        locale: _de,
      ),
    );
    await tester.pump();
    final word = tester.widget<Text>(find.text('BUZZERN'));
    expect(word.maxLines, 1);
    expect(word.softWrap, isFalse);
    // Smaller than the cap, so nothing is cut off either.
    final cap = tester.getRect(find.byType(BuzzerButton));
    expect(tester.getRect(find.text('BUZZERN')).width, lessThan(cap.width));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a pin stands on its place with and without a name', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        const LocationMap(
          center: GeoPoint(20, 0),
          zoom: 2,
          labelSize: 22,
          pins: [
            LocationPin(
              point: GeoPoint(20, 0),
              color: Colors.red,
              label: 'Rot',
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    final map = tester.getCenter(find.byType(FlutterMap));
    final pin = tester.getRect(find.byIcon(Icons.location_on));
    expect(pin.bottomCenter.dx, moreOrLessEquals(map.dx, epsilon: 1));
    expect(pin.bottomCenter.dy, moreOrLessEquals(map.dy, epsilon: 1));
    expect(tester.getRect(find.text('Rot')).top, greaterThanOrEqualTo(map.dy));
  });

  testWidgets('questions to rate are shown without Markdown', (tester) async {
    await tester.pumpWidget(
      _app(
        QuestionRatingsView(
          questions: const [
            ProtocolQuestion(
              number: 1,
              questionId: 'q',
              prompt: '**Welche Stadt**?',
              solution: '',
              answers: [],
            ),
          ],
          ratings: const {},
          onRate: (_, _) {},
        ),
      ),
    );
    await tester.tap(find.byType(ExpansionTile));
    await tester.pumpAndSettle();
    expect(find.text('1. Welche Stadt?'), findsOneWidget);
  });

  testWidgets('numbers use the decimal separator of the language', (
    tester,
  ) async {
    for (final (locale, text) in [
      (_de, '300,5 m · -29,5 m'),
      (const Locale('en'), '300.5 m · -29.5 m'),
    ]) {
      late String shown;
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) {
              shown = context.decimals('300.5 m · -29.5 m');
              return const SizedBox();
            },
          ),
          locale: locale,
        ),
      );
      await tester.pumpAndSettle();
      expect(shown, text);
    }
  });

  test('no message of the catalog is a placeholder alone', () {
    // As a template it would match every text of the engine and keep it
    // from being translated.
    const german = AppLocalizations(Locale('de'));
    expect(german.text('10 pts + up to 10 speed'), isNot(contains('pts')));
    for (final key in germanMessages.keys) {
      expect(key.replaceAll(RegExp(r'\{\d+\}'), '').trim(), isNotEmpty);
    }
  });

  test('equal points share the place of a meme round', () {
    MemeResult result(String id, int points) => MemeResult(
      authorId: id,
      entry: const MemeEntry(imageId: 'i'),
      points: points,
    );
    final round = [result('a', 6), result('b', 6), result('c', 4)];
    expect(
      [for (final result in round) memeResultPlace(round, result)],
      [1, 1, 3],
    );
  });

  testWidgets('a Meme-Party asks for no team', (tester) async {
    (String?, String)? joined;
    final lobby = ServerMessage.decode(
      const LobbySnapshotMessage(teams: {}, solo: true).encode(),
    );
    await tester.pumpWidget(
      _app(
        TeamJoinView(
          lobby: lobby as LobbySnapshotMessage,
          onJoin: (id, code) => joined = (id, code),
          onCreate: (_, _) {},
          onBack: () {},
        ),
        locale: _de,
      ),
    );
    await tester.pump();
    expect(find.text('Mitspielen'), findsOneWidget);
    expect(find.byType(DropdownButtonFormField<String>), findsNothing);
    expect(find.text('Team erstellen und beitreten'), findsNothing);
    await tester.tap(find.text('Spiel beitreten'));
    expect(joined, (null, ''));
  });

  group('main menu of a player', () {
    testWidgets('an invitation link offers it', (tester) async {
      var home = 0;
      await tester.pumpWidget(
        MaterialApp(home: PlayerPage(onHome: () => home++)),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.byKey(const ValueKey('player-home')));
      await tester.pump();
      // Nobody plays yet, so nothing is asked.
      expect(home, 1);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('opened from the menu the back arrow leads there', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => unawaited(
                Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const PlayerPage()),
                ),
              ),
              child: const Text('Menu'),
            ),
          ),
        ),
      );
      Future<void> settle() async {
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
      }

      await tester.tap(find.text('Menu'));
      await settle();
      expect(find.byType(PlayerPage), findsOneWidget);
      expect(find.byKey(const ValueKey('player-home')), findsNothing);
      await tester.pageBack();
      await settle();
      expect(find.byType(PlayerPage), findsNothing);
      expect(find.text('Menu'), findsOneWidget);
    });
  });
}
