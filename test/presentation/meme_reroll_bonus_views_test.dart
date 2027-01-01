/// The bonus for drawing seldom on the screens: what a template is still worth
/// while it is captioned, the host's switch, and the result of the round.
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
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:quizmo/presentation/memes/meme_host.dart';
import 'package:quizmo/presentation/memes/meme_library_access.dart';
import 'package:quizmo/presentation/memes/meme_party_options.dart';
import 'package:quizmo/presentation/memes/meme_server_access.dart';
import 'package:quizmo/presentation/memes/meme_view.dart';
import 'package:quizmo/presentation/player/player_page.dart';
import 'package:quizmo/presentation/player/player_session_cubit.dart';
import 'package:quizmo/presentation/spectator/tv_canvas.dart';

Finder _key(String value) => find.byKey(ValueKey(value));

Widget _app(Widget child, {double textScale = 1}) => MaterialApp(
  locale: const Locale('de'),
  supportedLocales: const [Locale('de'), Locale('en')],
  localizationsDelegates: [
    AppLocalizations.delegate,
    ...GlobalMaterialLocalizations.delegates,
  ],
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context)
        .copyWith(textScaler: TextScaler.linear(textScale)),
    child: child!,
  ),
  home: Scaffold(body: child),
);

void main() {
  late MemeLibrary library;
  late Quiz quiz;
  late PreviewSession session;
  late List<String> ids;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await ensureMemeFonts();
  });

  setUp(() async {
    MemePartyStore.use(MemePartyStore());
    addTearDown(() => MemePartyStore.use(MemePartyStore()));
    MemeServerAccess.use(MemeServerAccess(null));
    final access = MemeLibraryAccess(MemeLibraryRepository.memory());
    MemeLibraryAccess.use(access);
    var (lib, created) = const MemeLibrary().createSet('classic');
    lib = lib.addToSet(created.id, [
      for (var i = 0; i < 12; i++)
        MemeImage(
          asset: MediaAsset.upload(
            Uint8List.fromList(
              img.encodePng(
                img.Image(width: 80 + i, height: 60)
                  ..clear(img.ColorRgb8(30, 90, 30)),
              ),
            ),
            'png',
          ),
          name: 'meme$i',
        ),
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
        writeSeconds: 0,
      ),
    );
  });

  MemeState meme() => session.engine.state.game.meme!;

  Future<void> send(WidgetTester tester, QuizEngineEvent event) async {
    session.send(event);
    await tester.runAsync(session.flush);
    await tester.pumpAndSettle();
  }

  /// A party whose first round is being captioned.
  Future<void> party(
    WidgetTester tester, {
    bool bonus = true,
    bool begin = true,
  }) async {
    MemePartyStore.instance.choice = (
      rerollBonus: bonus,
      guess: false,
      finale: false,
      finalePoints: 0,
    );
    session = PreviewSession(quiz, meme: memeStateFor(quiz, library));
    addTearDown(session.close);
    ids = [
      for (var i = 1; i <= 3; i++) session.addParticipant(name: 'Person $i'),
    ];
    // Nothing moves on by itself while a test looks at the screen.
    await send(tester, const SetMemeManualVotingEvent(true));
    if (!begin) return;
    await send(tester, const StartGameEvent());
    await send(tester, const StartMemeRoundEvent());
    expect(meme().phase, MemePhase.writing);
  }

  /// Everybody hands in, and everybody likes every meme but the [unloved].
  Future<void> play(WidgetTester tester, {String? unloved}) async {
    for (final MapEntry(key: player, value: image)
        in meme().assignments.entries.toList()) {
      await send(
        tester,
        SubmitMemeEvent(
          playerId: player,
          entry: MemeEntry(imageId: image, texts: const ['Text']),
        ),
      );
    }
    while (meme().phase == MemePhase.voting) {
      final author = meme().currentAuthorId;
      final index = meme().votingIndex;
      for (final id in ids) {
        if (id == author) continue;
        session.send(
          RateMemeEvent(
            playerId: id,
            votingIndex: index,
            vote: author == unloved ? MemeVote.dislike : MemeVote.like,
          ),
        );
      }
      await send(tester, NextMemeEvent(votingIndex: index));
    }
    expect(meme().phase, MemePhase.roundResult);
  }

  Widget phone(String id, {double textScale = 1}) {
    final cubit = PlayerSessionCubit.local(
      playerId: id,
      initialGame: session.guestGameFor(id),
      snapshots: session.guestSnapshotsFor(id),
      send: session.send,
      now: () => session.clock.nowMicros,
    );
    addTearDown(cubit.close);
    return _app(
      BlocProvider.value(value: cubit, child: const LocalPlayerBoard()),
      textScale: textScale,
    );
  }

  Widget host() => _app(
    BlocBuilder<QuizEngineBloc, QuizEngineState>(
      bloc: session.engine,
      builder: (_, state) => ListView(
        children: [
          MemeHostPanel(game: state.game, engine: session.engine),
          MemeHostSettings(game: state.game, engine: session.engine),
        ],
      ),
    ),
  );

  void size(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.ensureVisible(_key(key));
    await tester.pumpAndSettle();
    await tester.tap(_key(key));
    await tester.runAsync(session.flush);
    await tester.pumpAndSettle();
  }

  String hint(WidgetTester tester) =>
      tester.widget<Text>(_key('meme-reroll-bonus-hint')).data!;

  testWidgets('the phone says what staying is worth, and what it gave', (
    tester,
  ) async {
    size(tester, const Size(360, 740));
    await party(tester);
    final me = ids.first;
    await tester.pumpWidget(phone(me));
    await tester.pumpAndSettle();
    expect(hint(tester), '+2 Bonus fürs Behalten, wenn dein Meme gefällt');
    await tap(tester, 'meme-reroll');
    expect(hint(tester), '+1 Bonus fürs Behalten, wenn dein Meme gefällt');
    await play(tester);
    expect(_key('meme-reroll-bonus-hint'), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(ValueKey('meme-result-$me'), skipOffstage: false),
        matching: find.text('+1 Bonus', skipOffstage: false),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('the bonus is gone after the second new picture', (tester) async {
    size(tester, const Size(360, 740));
    await party(tester);
    await tester.pumpWidget(phone(ids.first));
    await tester.pumpAndSettle();
    await tap(tester, 'meme-reroll');
    await tap(tester, 'meme-reroll');
    expect(hint(tester), 'Kein Bonus mehr in dieser Runde');
    // Drawing goes on as before.
    expect(
      tester.widget<ButtonStyleButton>(_key('meme-reroll')).onPressed,
      isNotNull,
    );
    // Handed in: nothing left to decide.
    await tap(tester, 'meme-submit');
    expect(_key('meme-reroll-bonus-hint'), findsNothing);
  });

  testWidgets('without the bonus the page stays as it was', (tester) async {
    size(tester, const Size(360, 740));
    await party(tester, bonus: false);
    await tester.pumpWidget(phone(ids.first));
    await tester.pumpAndSettle();
    expect(_key('meme-reroll'), findsOneWidget);
    expect(_key('meme-reroll-bonus-hint'), findsNothing);
    await play(tester);
    expect(find.textContaining('Bonus', skipOffstage: false), findsNothing);
  });

  testWidgets('a small phone with large text has room for both', (
    tester,
  ) async {
    size(tester, const Size(320, 640));
    await party(tester);
    await tester.pumpWidget(phone(ids.first, textScale: 2));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final words = tester.getRect(_key('meme-reroll-bonus-hint'));
    final button = tester.getRect(_key('meme-reroll'));
    expect(words.overlaps(button), isFalse);
    expect(words.width, greaterThan(200));
    expect(button.right, lessThanOrEqualTo(320));
  });

  testWidgets('the host changes the points between two rounds', (tester) async {
    size(tester, const Size(1000, 3200));
    await party(tester, bonus: false, begin: false);
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    await tap(tester, 'meme-reroll-bonus');
    expect(meme().playsRerollBonus, isTrue);
    expect(
      find.textContaining('nach einmal Neu ziehen noch +1'),
      findsOneWidget,
    );
    await tester.enterText(_key('meme-reroll-bonus-points-2'), '6');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.runAsync(session.flush);
    await tester.pumpAndSettle();
    expect(meme().rerollBonusPoints, 6);
    expect(
      find.textContaining('nach einmal Neu ziehen noch +3'),
      findsOneWidget,
    );

    await send(tester, const StartGameEvent());
    await send(tester, const StartMemeRoundEvent());
    // Locked during a round, and it says so.
    expect(
      tester.widget<SwitchListTile>(_key('meme-reroll-bonus')).onChanged,
      isNull,
    );
    expect(
      find.text('Lässt sich nach dieser Runde wieder ändern.'),
      findsOneWidget,
    );
    expect(_key('meme-reroll-bonus-points-6'), findsNothing);
    await play(tester, unloved: ids.last);
    // Nobody liked the last one.
    expect(find.text('+6 Bonus'), findsNWidgets(2));
    await tap(tester, 'meme-reroll-bonus');
    expect(meme().playsRerollBonus, isFalse);
  });

  testWidgets('the TV shows it in words for screen readers too', (
    tester,
  ) async {
    size(tester, const Size(1920, 1080));
    await party(tester);
    await send(tester, RerollMemeEvent(ids.last));
    await play(tester);
    await tester.pumpWidget(_app(TvCanvas(game: session.guestGame)));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('+2 Bonus'), findsNWidgets(2));
    expect(find.text('+1 Bonus'), findsOneWidget);
    expect(
      tester.widget<Text>(find.text('+1 Bonus')).style!.fontSize,
      greaterThanOrEqualTo(22),
    );
    expect(
      find.bySemanticsLabel(RegExp(r'Bonus fürs erste Bild: \+2')),
      findsNWidgets(2),
    );
    expect(
      find.bySemanticsLabel(RegExp(r'Bonus für nur einmal Neu ziehen: \+1')),
      findsOneWidget,
    );
  });
}
