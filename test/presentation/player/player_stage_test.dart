/// The own TV view of a player at a computer: the stage and the controls side
/// by side, everything on the page exactly once.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:quizmo/core/data/meme_library_repository.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/simulation/preview_session.dart';
import 'package:quizmo/presentation/common/buzzer_button.dart';
import 'package:quizmo/presentation/common/jeopardy_board_view.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:quizmo/presentation/memes/meme_host.dart';
import 'package:quizmo/presentation/memes/meme_library_access.dart';
import 'package:quizmo/presentation/memes/meme_party_options.dart';
import 'package:quizmo/presentation/memes/meme_server_access.dart';
import 'package:quizmo/presentation/memes/meme_view.dart';
import 'package:quizmo/presentation/player/player_page.dart';
import 'package:quizmo/presentation/player/player_session_cubit.dart';
import 'package:quizmo/presentation/settings/chat_settings.dart';
import 'package:quizmo/presentation/settings/stage_settings.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

const _laptop = Size(1366, 640);
const _desktop = Size(1920, 950);
const _phone = Size(390, 844);

Uint8List _png(int width) => Uint8List.fromList(
  img.encodePng(
    img.Image(width: width, height: 60)..clear(img.ColorRgb8(30, 90, 30)),
  ),
);

final _picture = ImageAttachment(asset: MediaAsset.upload(_png(90), 'png'));

const _choice = MultipleChoiceQuestion(
  id: 'choice',
  prompt: 'Hauptstadt von Frankreich?',
  timeLimit: Duration(minutes: 5),
  options: [
    AnswerOption(id: 'a', label: 'Paris'),
    AnswerOption(id: 'b', label: 'Rom'),
  ],
  correctOptionId: 'a',
);
final _text = ShortAnswerQuestion(
  id: 'text',
  prompt: 'Was ist das?',
  timeLimit: Duration(minutes: 5),
  acceptedAnswers: const ['Haus'],
  media: [_picture],
);
const _buzzer = BuzzerQuestion(
  id: 'buzzer',
  prompt: 'Der Rote Planet?',
  timeLimit: Duration(minutes: 5),
  expectedAnswer: 'Mars',
);
final _pin = ImagePinQuestion(
  id: 'pin',
  prompt: 'Wo ist die Sonne?',
  timeLimit: Duration(minutes: 5),
  media: [_picture],
  areas: const [PinArea(left: 0, top: 0, right: .2, bottom: .2)],
);
const _ordering = OrderingQuestion(
  id: 'ordering',
  prompt: 'Von alt nach neu?',
  timeLimit: Duration(minutes: 5),
  items: [
    AnswerOption(id: 'w', label: 'Rad'),
    AnswerOption(id: 't', label: 'Telefon'),
  ],
  correctOrder: ['w', 't'],
);
const _estimation = EstimationQuestion(
  id: 'estimation',
  prompt: 'Wie hoch?',
  timeLimit: Duration(minutes: 5),
  correctValue: 8849,
  minAccepted: 8000,
  maxAccepted: 9000,
);
const _trueFalse = TrueFalseQuestion(
  id: 'truefalse',
  prompt: 'Honig verdirbt nie.',
  timeLimit: Duration(minutes: 5),
  correctAnswer: true,
);
const _location = LocationQuestion(
  id: 'location',
  prompt: 'Wo liegt Rom?',
  timeLimit: Duration(minutes: 5),
  target: GeoPoint(41.9, 12.5),
);

Quiz _quiz(
  List<Question> questions, {
  QuizFormat format = const StandardFormat(),
  List<InfoSlide> slides = const [],
}) => Quiz(
  id: 'quiz',
  name: 'Quizabend',
  description: 'Test',
  category: 'Test',
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
  questions: questions,
  slides: slides,
  format: format,
);

const _stage = ValueKey('player-stage');
const _side = ValueKey('stage-controls');
const _toggle = ValueKey('stage-toggle');
const _progress = ValueKey('stage-answer-progress');

Finder _on(Key side, Finder matching) =>
    find.descendant(of: find.byKey(side), matching: matching);

void main() {
  // Before the tests, not with the first meme: there the font arrives when the
  // test is over and asks for a frame, which newer Flutter versions take for
  // an animation that nobody stopped.
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await ensureMemeFonts();
  });

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    StageSettings.useSettings(StageSettings(initial: true));
    addTearDown(() => StageSettings.useSettings(StageSettings()));
    // Closed again after the test that writes in it.
    ChatSettings.useSettings(ChatSettings());
  });

  void size(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  /// A game of [quiz] with the page of its first player on the screen.
  Future<(PreviewSession, List<String>)> open(
    WidgetTester tester,
    Quiz quiz, {
    Size window = _laptop,
    MemeState? meme,
  }) async {
    size(tester, window);
    final session = PreviewSession(quiz, meme: meme);
    addTearDown(session.close);
    final ids = [
      for (final name in ['Ada', 'Linus', 'Grace'])
        session.addParticipant(name: name),
    ];
    await tester.runAsync(session.flush);
    final cubit = PlayerSessionCubit.local(
      playerId: ids.first,
      initialGame: session.guestGameFor(ids.first),
      snapshots: session.guestSnapshotsFor(ids.first),
      send: session.send,
      now: () => session.clock.nowMicros,
    );
    addTearDown(cubit.close);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('de'),
        supportedLocales: const [Locale('de'), Locale('en')],
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        home: Scaffold(
          body: BlocProvider.value(
            value: cubit,
            child: const LocalPlayerBoard(),
          ),
        ),
      ),
    );
    return (session, ids);
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 400));
    }
  }

  Future<void> send(
    WidgetTester tester,
    PreviewSession session,
    List<QuizEngineEvent> events,
  ) async {
    events.forEach(session.send);
    await settle(tester);
  }

  /// Lets what the player did on the page reach the game and come back.
  Future<void> play(WidgetTester tester, PreviewSession session) =>
      send(tester, session, const []);

  const reveal = [EndRoundEvent(), RevealRoundEvent()];

  group('which devices have it', () {
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    test('a computer without a choice, a phone only when asked for', () {
      for (final (platform, visible) in [
        (TargetPlatform.windows, true),
        (TargetPlatform.macOS, true),
        (TargetPlatform.linux, true),
        (TargetPlatform.android, false),
        (TargetPlatform.iOS, false),
      ]) {
        debugDefaultTargetPlatformOverride = platform;
        expect(StageSettings().visible, visible, reason: '$platform');
        expect(StageSettings(initial: !visible).visible, !visible);
      }
    });

    test('the choice is remembered on the device', () async {
      await StageSettings().save(false);
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final later = StageSettings();
      expect(later.visible, isTrue);
      await later.load();
      expect(later.visible, isFalse);
    });

    testWidgets('a phone or a small window keeps the page of a phone', (
      tester,
    ) async {
      final (session, _) = await open(tester, _quiz([_choice]), window: _phone);
      await send(tester, session, const [
        StartGameEvent(),
        StartRoundEvent('choice'),
      ]);
      expect(find.byKey(_stage), findsNothing);
      expect(find.byKey(_toggle), findsNothing);
      for (final window in const [Size(1000, 900), Size(1366, 420)]) {
        size(tester, window);
        await settle(tester);
        expect(find.byKey(_stage), findsNothing, reason: '$window');
      }
      size(tester, _laptop);
      await settle(tester);
      expect(find.byKey(_stage), findsOneWidget);
    });
  });

  testWidgets('question, options and codes are on the page once', (
    tester,
  ) async {
    final (session, ids) = await open(tester, _quiz([_choice]));
    await settle(tester);
    // Whoever is in needs no code to join.
    expect(_on(_stage, find.text('Ada')), findsOneWidget);
    expect(find.textContaining('http'), findsNothing);

    await send(tester, session, const [
      StartGameEvent(),
      StartRoundEvent('choice'),
    ]);
    final prompt = find.textContaining('Hauptstadt', findRichText: true);
    expect(prompt, findsOneWidget);
    expect(_on(_stage, prompt), findsOneWidget);
    expect(find.text('Paris'), findsOneWidget);
    expect(_on(_side, find.text('Paris')), findsOneWidget);
    expect(_on(_stage, find.byKey(_progress)), findsOneWidget);
    expect(find.byKey(const ValueKey('stage-standings')), findsOneWidget);
    expect(find.byKey(const ValueKey('round-progress')), findsNothing);

    await tester.tap(find.text('Paris'));
    await play(tester, session);
    expect(
      session.engine.state.game.round.answers[ids.first],
      isA<MultipleChoiceAnswer>(),
    );

    // The solution stands on both sides: everybody's and the own.
    await send(tester, session, reveal);
    expect(_on(_stage, find.text('Paris')), findsOneWidget);
    expect(_on(_side, find.text('Paris')), findsOneWidget);
    expect(find.byKey(_progress), findsNothing);
    expect(find.byKey(const ValueKey('round-overview')), findsNothing);
  });

  testWidgets('every kind of question, slides and the end fit on every '
      'computer', (tester) async {
    final questions = [
      _choice,
      _text,
      _buzzer,
      _pin,
      _ordering,
      _estimation,
      _trueFalse,
      _location,
    ];
    final (session, _) = await open(
      tester,
      _quiz(
        questions,
        slides: const [InfoSlide(id: 'slide', title: 'Pause')],
      ),
    );
    Future<void> check(String what) async {
      for (final window in [_laptop, _desktop, const Size(1080, 520)]) {
        size(tester, window);
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull, reason: '$what at $window');
      }
    }

    await check('lobby');
    await send(tester, session, const [StartGameEvent()]);
    await check('before the first question');
    for (final question in questions) {
      await send(tester, session, [StartRoundEvent(question.id)]);
      await check(question.id);
      expect(
        find.textContaining(question.prompt, findRichText: true),
        findsOneWidget,
        reason: '${question.id} is asked once',
      );
      await send(tester, session, reveal);
      await check('${question.id} revealed');
    }
    await send(tester, session, const [ShowSlideEvent('slide')]);
    await check('slide');
    expect(find.text('Pause'), findsOneWidget);
    await send(tester, session, const [FinishQuizEvent(early: true)]);
    await check('end');
    size(tester, _laptop);
    await settle(tester);
    expect(find.byKey(_stage), findsOneWidget);
    expect(find.text('Quiz beendet'), findsOneWidget);
    expect(find.byKey(const ValueKey('own-placement')), findsOneWidget);
  });

  testWidgets('a picture to mark takes the large side until the reveal', (
    tester,
  ) async {
    final (session, ids) = await open(tester, _quiz([_pin]));
    await send(tester, session, const [
      StartGameEvent(),
      StartRoundEvent('pin'),
    ]);
    expect(find.byKey(_stage), findsNothing);
    final grid = find.byKey(const ValueKey('pin-grid-cell'));
    final confirm = find.text('Markierung bestätigen');
    expect(grid, findsOneWidget);
    expect(_on(_side, grid), findsNothing);
    // Reachable without scrolling on a laptop.
    expect(tester.getRect(confirm).bottom, lessThan(_laptop.height));

    await tester.tap(grid);
    await settle(tester);
    await tester.tap(find.text('A1').last);
    await settle(tester);
    await tester.tap(confirm);
    await play(tester, session);
    expect(
      session.engine.state.game.round.answers[ids.first],
      isA<ImagePinAnswer>(),
    );
    await send(tester, session, reveal);
    expect(find.byKey(_stage), findsOneWidget);
    expect(grid, findsNothing, reason: 'nothing to mark any more');
  });

  testWidgets('a half typed answer survives hiding and showing the view', (
    tester,
  ) async {
    final (session, _) = await open(tester, _quiz([_text]));
    await send(tester, session, const [
      StartGameEvent(),
      StartRoundEvent('text'),
    ]);
    final field = _on(_side, find.byType(TextField)).first;
    await tester.enterText(field, 'Ein Ha');
    await settle(tester);
    expect(find.byTooltip('TV-Ansicht ausblenden'), findsOneWidget);
    await tester.tap(find.byKey(_toggle));
    await settle(tester);
    expect(find.byKey(_stage), findsNothing);
    expect(find.byTooltip('TV-Ansicht anzeigen'), findsOneWidget);
    expect(find.text('Ein Ha'), findsOneWidget);
    await tester.tap(find.byKey(_toggle));
    await settle(tester);
    expect(find.byKey(_stage), findsOneWidget);
    expect(find.text('Ein Ha'), findsOneWidget);
  });

  group('the space bar', () {
    bool hinted(WidgetTester tester) => tester
        .widget<Visibility>(
          find.ancestor(
            of: find.byKey(const ValueKey('buzzer-space-hint')),
            matching: find.byType(Visibility),
          ),
        )
        .visible;

    Future<(PreviewSession, List<String>)> buzzer(
      WidgetTester tester, {
      Future<void> Function()? before,
    }) async {
      final (session, ids) = await open(tester, _quiz([_buzzer]));
      await send(tester, session, const [StartGameEvent()]);
      await before?.call();
      await send(tester, session, const [StartRoundEvent('buzzer')]);
      await tester.runAsync(() => session.advance(const Duration(seconds: 5)));
      await settle(tester);
      return (session, ids);
    }

    testWidgets('buzzes', (tester) async {
      final (session, ids) = await buzzer(tester);
      expect(_on(_side, find.byType(BuzzerButton)), findsOneWidget);
      expect(hinted(tester), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await play(tester, session);
      expect(
        session.engine.state.game.round.buzzerQueue.map((p) => p.playerId),
        [ids.first],
      );
    });

    testWidgets('does not buzz for whoever was writing in the chat', (
      tester,
    ) async {
      final (session, _) = await buzzer(
        tester,
        before: () async {
          await tester.tap(find.byKey(const ValueKey('chat-toggle')));
          await settle(tester);
          await tester.tap(find.byKey(const ValueKey('chat-input')));
          await settle(tester);
        },
      );
      expect(find.byKey(const ValueKey('chat-input')), findsOneWidget);
      expect(hinted(tester), isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await play(tester, session);
      expect(session.engine.state.game.round.buzzerQueue, isEmpty);
    });
  });

  testWidgets('the field of a Jeopardy board is picked on the large board', (
    tester,
  ) async {
    const board = JeopardyBoard(
      categories: [
        JeopardyCategory(
          name: 'Länder',
          cells: [JeopardyCell(questionId: 'buzzer')],
        ),
      ],
      rowPoints: [200],
    );
    final (session, ids) = await open(
      tester,
      _quiz([_buzzer], format: const JeopardyFormat(board)),
    );
    await send(tester, session, const [StartGameEvent()]);
    expect(find.byType(JeopardyBoardView), findsOneWidget);
    expect(_on(_stage, find.byType(JeopardyBoardView)), findsOneWidget);
    final jeopardy = session.engine.state.game.jeopardy!;
    expect(
      jeopardy.currentTeamId,
      ids.first,
      reason: 'the first player picks first',
    );
    await tester.tap(_on(_stage, find.text('200')));
    await play(tester, session);
    expect(session.engine.state.game.jeopardy!.pendingPickQuestionId, 'buzzer');
  });

  testWidgets('the Meme-Party: the own template is large, then the stage', (
    tester,
  ) async {
    MemePartyStore.use(MemePartyStore());
    MemeServerAccess.use(MemeServerAccess(null));
    final access = MemeLibraryAccess(MemeLibraryRepository.memory());
    MemeLibraryAccess.use(access);
    var (library, created) = const MemeLibrary().createSet('classic');
    library = library.addToSet(created.id, [
      for (var i = 0; i < 6; i++)
        MemeImage(
          asset: MediaAsset.upload(_png(80 + i), 'png'),
          name: 'meme$i',
        ),
    ]);
    library = (await tester.runAsync(() => access.update((_) => library)))!;
    final quiz = _quiz(
      const [],
      format: MemeFormat(
        sets: [library.sets[created.id]!.ref],
        rounds: 1,
        writeSeconds: 0,
      ),
    );
    MemePartyStore.instance.choice = (
      rerollBonus: true,
      guess: true,
      finale: true,
      finalePoints: 2,
    );
    final (session, ids) = await open(
      tester,
      quiz,
      meme: memeStateFor(quiz, library),
    );
    MemeState meme() => session.engine.state.game.meme!;
    // The views of the party are loaded when needed.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await settle(tester);
    expect(find.byKey(_stage), findsOneWidget);

    await send(tester, session, const [
      SetMemeManualVotingEvent(true),
      StartGameEvent(),
      StartMemeRoundEvent(),
    ]);
    expect(find.byKey(_stage), findsNothing);
    expect(find.byKey(const ValueKey('meme-editor-preview')), findsOneWidget);
    // What the picture is worth stands next to the button that changes it.
    final bonus = find.byKey(const ValueKey('meme-reroll-bonus-hint'));
    final reroll = find.byKey(const ValueKey('meme-reroll'));
    expect(tester.widget<Text>(bonus).data, startsWith('+2 Bonus'));
    expect(tester.getRect(bonus).right, lessThan(tester.getRect(reroll).left));
    await tester.tap(reroll);
    await play(tester, session);
    expect(tester.widget<Text>(bonus).data, startsWith('+1 Bonus'));
    expect(_on(_side, find.byType(MemeView)), findsNothing);
    await tester.enterText(
      _on(_side, find.byType(TextField)).first,
      'Text von Ada',
    );
    await settle(tester);
    await tester.tap(_on(_side, find.text('Meme abgeben')));
    await play(tester, session);
    expect(meme().entries.keys, [ids.first]);

    for (final id in ids.skip(1)) {
      session.send(
        SubmitMemeEvent(
          playerId: id,
          entry: MemeEntry(
            imageId: meme().assignments[id]!,
            texts: const ['x'],
          ),
        ),
      );
    }
    await play(tester, session);
    expect(meme().phase, MemePhase.voting);
    while (meme().phase == MemePhase.voting) {
      // One meme on the page, large; rating and guessing beside it.
      expect(_on(_stage, find.byType(MemeView)), findsOneWidget);
      expect(_on(_side, find.byType(MemeView)), findsNothing);
      if (meme().currentAuthorId != ids.first) {
        expect(_on(_side, find.text('Like')), findsOneWidget);
        expect(_on(_side, find.text("Wer war's?")), findsOneWidget);
      }
      await send(tester, session, [
        NextMemeEvent(votingIndex: meme().votingIndex),
      ]);
    }
    expect(meme().phase, MemePhase.roundResult);
    await send(tester, session, const [StartMemeRoundEvent()]);
    while (meme().phase == MemePhase.finaleShow) {
      expect(_on(_side, find.byType(MemeView)), findsNothing);
      await send(tester, session, const [NextMemeFinaleEvent()]);
    }
    expect(meme().phase, MemePhase.finaleVote);
    expect(_on(_stage, find.byType(MemeView)), findsNWidgets(3));
    expect(_on(_side, find.byType(MemeView)), findsNothing);
    final own = meme().finaleMemes.indexWhere((m) => m.authorId == ids.first);
    final pick = own == 0 ? 2 : 1;
    await tester.tap(_on(_side, find.text('Meme $pick wählen')));
    await play(tester, session);
    expect(meme().finale!.votes.keys, [ids.first]);
    await send(tester, session, const [NextMemeFinaleEvent()]);
    expect(meme().phase, MemePhase.finaleResult);
    await send(tester, session, const [StartMemeRoundEvent()]);
    expect(meme().phase, MemePhase.finished);
    expect(find.byKey(_stage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
