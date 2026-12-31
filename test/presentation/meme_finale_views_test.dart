/// The finale of a Meme-Party (#245) on the screens: the host's choice when
/// hosting, the show, the vote on the phone, the TV and the result.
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
import 'package:quizmo/presentation/memes/meme_party_options.dart';
import 'package:quizmo/presentation/memes/meme_host.dart';
import 'package:quizmo/presentation/memes/meme_library_access.dart';
import 'package:quizmo/presentation/memes/meme_server_access.dart';
import 'package:quizmo/presentation/player/player_page.dart';
import 'package:quizmo/presentation/player/player_session_cubit.dart';
import 'package:quizmo/presentation/spectator/tv_canvas.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

MemeImage _template(int width) => MemeImage(
  asset: MediaAsset.upload(
    Uint8List.fromList(
      img.encodePng(
        img.Image(width: width, height: 60)..clear(img.ColorRgb8(30, 90, 30)),
      ),
    ),
    'png',
  ),
  name: 'meme$width',
);

Finder _key(String value) => find.byKey(ValueKey(value));

Widget _app(Widget child) => MaterialApp(
  locale: const Locale('de'),
  supportedLocales: const [Locale('de'), Locale('en')],
  localizationsDelegates: [
    AppLocalizations.delegate,
    ...GlobalMaterialLocalizations.delegates,
  ],
  home: Scaffold(body: child),
);

void main() {
  late MemeLibrary library;
  late Quiz quiz;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    MemePartyStore.use(MemePartyStore());
    addTearDown(() {
      SharedPreferencesAsyncPlatform.instance = null;
      MemePartyStore.use(MemePartyStore());
    });
    MemeServerAccess.use(MemeServerAccess(null));
    final access = MemeLibraryAccess(MemeLibraryRepository.memory());
    MemeLibraryAccess.use(access);
    var (lib, created) = const MemeLibrary().createSet('classic');
    lib = lib.addToSet(created.id, [
      for (var i = 0; i < 6; i++) _template(80 + i),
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
        rounds: 1,
        writeSeconds: 0,
      ),
    );
  });

  /// A party after its last round: the first player's meme got the likes.
  Future<(PreviewSession, List<String>)> party(
    WidgetTester tester, {
    int players = 3,
    int points = 0,
  }) async {
    MemePartyStore.instance.choice = (
      rerollBonus: false,
      guess: false,
      finale: true,
      finalePoints: points,
    );
    final session = PreviewSession(quiz, meme: memeStateFor(quiz, library));
    addTearDown(session.close);
    final ids = [
      for (var i = 0; i < players; i++)
        session.addParticipant(name: 'Person ${i + 1}'),
    ];
    MemeState meme() => session.engine.state.game.meme!;
    Future<void> send(QuizEngineEvent event) async {
      session.send(event);
      await tester.runAsync(session.flush);
    }

    // Nothing moves on by itself while a test looks at the screen.
    await send(const SetMemeManualVotingEvent(true));
    await send(const StartGameEvent());
    await send(const StartMemeRoundEvent());
    for (final MapEntry(key: player, value: image)
        in meme().assignments.entries) {
      await send(
        SubmitMemeEvent(
          playerId: player,
          entry: MemeEntry(
            imageId: image,
            texts: ['Text ${ids.indexOf(player) + 1}'],
          ),
        ),
      );
    }
    while (meme().phase == MemePhase.voting) {
      final author = meme().currentAuthorId;
      for (final voter in ids) {
        if (voter == author) continue;
        await send(
          RateMemeEvent(
            playerId: voter,
            votingIndex: meme().votingIndex,
            vote: author == ids.first ? MemeVote.like : MemeVote.neutral,
          ),
        );
      }
      await send(NextMemeEvent(votingIndex: meme().votingIndex));
    }
    expect(meme().phase, MemePhase.roundResult);
    return (session, ids);
  }

  PlayerSessionCubit phone(PreviewSession session, String id) {
    final cubit = PlayerSessionCubit.local(
      playerId: id,
      initialGame: session.guestGameFor(id),
      snapshots: session.guestSnapshotsFor(id),
      send: session.send,
      now: () => session.clock.nowMicros,
    );
    addTearDown(cubit.close);
    return cubit;
  }

  Widget board(PlayerSessionCubit cubit) =>
      _app(BlocProvider.value(value: cubit, child: const LocalPlayerBoard()));

  Widget host(PreviewSession session) => _app(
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

  testWidgets('the host chooses the extras when hosting, and they are '
      'remembered', (tester) async {
    // A small phone.
    size(tester, const Size(320, 640));
    Quiz? hosted;
    Future<void> open() async {
      hosted = null;
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () async =>
                  hosted = await prepareMemeHosting(context, quiz),
              child: const Text('host'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('host'));
      // The library and the stored choice are read first.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pumpAndSettle();
    }

    bool on(String key) => tester.widget<SwitchListTile>(_key(key)).value;
    await open();
    expect(on('meme-prepare-reroll-bonus'), isFalse);
    expect(on('meme-prepare-guess'), isFalse);
    expect(on('meme-prepare-finale'), isFalse);
    expect(_key('meme-prepare-finale-points'), findsNothing);
    await tester.ensureVisible(_key('meme-prepare-finale'));
    await tester.tap(_key('meme-prepare-finale'));
    await tester.pumpAndSettle();
    // The title alone, until the host wants points.
    expect(find.text('Es geht nur um den Titel.'), findsOneWidget);
    await tester.ensureVisible(_key('meme-prepare-finale-points'));
    await tester.tap(_key('meme-prepare-finale-points'));
    await tester.pumpAndSettle();
    expect(find.text('10 Punkte für das Meme des Abends.'), findsOneWidget);
    // Cancelled: nothing is chosen.
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    expect(memeStateFor(quiz, library)!.playsFinale, isFalse);
    expect(memeStateFor(quiz, library)!.playsRerollBonus, isFalse);

    await open();
    expect(on('meme-prepare-finale'), isFalse);
    await tester.ensureVisible(_key('meme-prepare-reroll-bonus'));
    await tester.tap(_key('meme-prepare-reroll-bonus'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(_key('meme-prepare-guess'));
    await tester.tap(_key('meme-prepare-guess'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(_key('meme-prepare-finale'));
    await tester.tap(_key('meme-prepare-finale'));
    await tester.pumpAndSettle();
    await tester.tap(_key('meme-prepare-host'));
    await tester.pumpAndSettle();
    // Not part of the quiz, but of the party that starts now.
    expect(hosted!.format, quiz.format);
    final started = memeStateFor(hosted!, library)!;
    expect(started.playsFinale, isTrue);
    expect(started.finalePoints, 0);
    expect(started.playsGuess, isTrue);
    expect(started.guessPoints, 1);
    expect(started.playsRerollBonus, isTrue);
    expect(started.rerollBonusPoints, 2);

    // After a restart of the app the switch is still on.
    MemePartyStore.use(MemePartyStore());
    await open();
    expect(on('meme-prepare-reroll-bonus'), isTrue);
    expect(on('meme-prepare-guess'), isTrue);
    expect(on('meme-prepare-finale'), isTrue);
    expect(on('meme-prepare-finale-points'), isFalse);
  });

  test('a device without storage keeps the choice for this run', () async {
    SharedPreferencesAsyncPlatform.instance = null;
    final store = MemePartyStore();
    expect((await store.load()).finale, isFalse);
    const choice = (
      rerollBonus: true,
      guess: true,
      finale: true,
      finalePoints: 10,
    );
    await store.save(choice);
    expect(await store.load(), choice);
  });

  testWidgets('the host leads through the finale', (tester) async {
    size(tester, const Size(1000, 3200));
    final (session, ids) = await party(tester);
    await tester.pumpWidget(host(session));
    await tester.pumpAndSettle();
    MemeState meme() => session.engine.state.game.meme!;
    Future<void> tap(String key) async {
      await tester.tap(_key(key));
      await tester.runAsync(session.flush);
      await tester.pumpAndSettle();
    }

    // Until it starts the host can still change it.
    expect(find.text('Finale starten'), findsOneWidget);
    await tap('meme-finale');
    expect(find.text('Meme-Party beenden'), findsOneWidget);
    expect(_key('meme-finale-points-0'), findsNothing);
    await tap('meme-finale');
    await tester.enterText(_key('meme-finale-points-0'), '25');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.runAsync(session.flush);
    await tester.pumpAndSettle();
    expect(meme().finalePoints, 25);

    await tap('meme-start-round');
    expect(find.text('Meme-Party · Finale'), findsOneWidget);
    expect(find.text('Meme 1 von 3.'), findsOneWidget);
    expect(
      tester.widget<SwitchListTile>(_key('meme-finale')).onChanged,
      isNull,
    );
    await tap('meme-finale-next');
    await tap('meme-finale-next');
    expect(find.text('Abstimmung starten'), findsOneWidget);
    await tap('meme-finale-next');
    expect(meme().phase, MemePhase.finaleVote);
    expect(
      find.text('Es fehlen noch: Person 1, Person 2, Person 3'),
      findsOneWidget,
    );
    session
      ..send(VoteMemeFinaleEvent(playerId: ids[0], authorId: ids[1]))
      ..send(VoteMemeFinaleEvent(playerId: ids[1], authorId: ids[0]));
    await tester.runAsync(session.flush);
    await tester.pumpAndSettle();
    expect(find.text('Es fehlen noch: Person 3'), findsOneWidget);
    session.send(VoteMemeFinaleEvent(playerId: ids[2], authorId: ids[1]));
    await tester.runAsync(session.flush);
    await tester.pumpAndSettle();
    await tap('meme-finale-next');
    expect(find.text('Das ist das Meme des Abends!'), findsOneWidget);
    expect(find.text('25 Punkte für das Meme des Abends.'), findsOneWidget);
    expect(find.text('1. Person 2'), findsOneWidget);
    expect(find.text('2 Stimmen'), findsOneWidget);
    expect(find.text('1 Stimme'), findsOneWidget);
    expect(find.text('0 Stimmen'), findsOneWidget);
    // The ratings of the round are no votes.
    expect(find.byType(MemeTally), findsNothing);
    expect(find.text('Meme-Party beenden'), findsOneWidget);
    await tap('meme-start-round');
    expect(meme().phase, MemePhase.finished);
  });

  testWidgets('the phone: watch, pick a favourite, change it', (tester) async {
    size(tester, const Size(360, 740));
    final (session, ids) = await party(tester);
    final player = phone(session, ids[0]);
    await tester.pumpWidget(board(player));
    await tester.pumpAndSettle();
    MemeFinale finale() => session.engine.state.game.meme!.finale!;
    Future<void> send(QuizEngineEvent event) async {
      session.send(event);
      await tester.runAsync(session.flush);
      await tester.pumpAndSettle();
    }

    await send(const StartMemeRoundEvent());
    var own = 0;
    for (var step = 0; step < 3; step++) {
      expect(find.text('Meme ${step + 1} von 3.'), findsOneWidget);
      // Whose meme it is stays open, except for the own one.
      expect(find.textContaining('Person'), findsNothing);
      if (_key('meme-own').evaluate().isNotEmpty) own++;
      await send(NextMemeFinaleEvent(step: step));
    }
    expect(own, 1);

    expect(find.text('Wählt euer Lieblings-Meme!'), findsOneWidget);
    final order = [for (final meme in finale().memes) meme.authorId];
    final ownNumber = order.indexOf(ids[0]) + 1;
    final others = [
      for (var number = 1; number <= 3; number++)
        if (number != ownNumber) number,
    ];
    // The own meme has no button.
    expect(_key('meme-finale-vote-$ownNumber'), findsNothing);
    Future<void> pick(int number) async {
      final button = _key('meme-finale-vote-$number');
      await tester.scrollUntilVisible(
        button,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pump();
      // It shows before the host answers.
      expect(find.text('Meme $number ist dein Favorit'), findsOneWidget);
      await tester.runAsync(session.flush);
      await tester.pumpAndSettle();
    }

    await pick(others.first);
    expect(finale().votes, {ids[0]: order[others.first - 1]});
    await pick(others.last);
    expect(finale().votes, {ids[0]: order[others.last - 1]});
    expect(find.text('Meme ${others.first} ist dein Favorit'), findsNothing);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 3000));
    await tester.pumpAndSettle();
    expect(
      find.text('Deine Stimme ist angekommen. Du kannst sie noch ändern.'),
      findsOneWidget,
    );

    // The author of the favourite is removed: the vote is free again.
    await send(KickPlayerEvent(order[others.last - 1]));
    expect(finale().votes, isEmpty);
    expect(
      find.text(
        'Du hast eine Stimme. Dein eigenes Meme kannst du nicht wählen.',
      ),
      findsOneWidget,
    );
    await pick(ownNumber == 1 ? 2 : 1);

    await send(const NextMemeFinaleEvent());
    expect(find.text('Das ist das Meme des Abends!'), findsOneWidget);
    expect(find.text('1 Stimme'), findsOneWidget);
    await send(const StartMemeRoundEvent());
    // At the end the finale stands above the rounds.
    await tester.scrollUntilVisible(
      _key('meme-finale-results'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('screen readers and keyboards get a button per meme', (
    tester,
  ) async {
    size(tester, const Size(360, 2400));
    final handle = tester.ensureSemantics();
    final (session, ids) = await party(tester);
    for (var i = 0; i < 4; i++) {
      session.send(
        i == 0 ? const StartMemeRoundEvent() : const NextMemeFinaleEvent(),
      );
    }
    await tester.runAsync(session.flush);
    await tester.pumpWidget(board(phone(session, ids[0])));
    await tester.pumpAndSettle();
    final finale = session.engine.state.game.meme!.finale!;
    final number =
        1 + finale.memes.indexWhere((meme) => meme.authorId != ids[0]);
    final button = _key('meme-finale-vote-$number');
    expect(
      tester.getSemantics(button),
      matchesSemantics(
        label: 'Meme $number wählen',
        isButton: true,
        hasEnabledState: true,
        isEnabled: true,
        isFocusable: true,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );
    await tester.tap(button);
    await tester.runAsync(session.flush);
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(button),
      matchesSemantics(
        label: 'Meme $number ist dein Favorit',
        isButton: true,
        hasEnabledState: true,
        isEnabled: true,
        isFocusable: true,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );
    handle.dispose();
  });

  testWidgets('nobody voted: a sentence instead of winners', (tester) async {
    size(tester, const Size(360, 740));
    final (session, ids) = await party(tester, points: 10);
    for (var i = 0; i < 5; i++) {
      session.send(
        i == 0 ? const StartMemeRoundEvent() : const NextMemeFinaleEvent(),
      );
    }
    await tester.runAsync(session.flush);
    expect(session.engine.state.game.meme!.phase, MemePhase.finaleResult);
    await tester.pumpWidget(board(phone(session, ids[0])));
    await tester.pumpAndSettle();
    expect(find.text('Im Finale hat niemand gewählt.'), findsOneWidget);
    expect(_key('meme-finale-results'), findsNothing);
    await tester.pumpWidget(_app(TvCanvas(game: session.guestGame)));
    await tester.pumpAndSettle();
    expect(find.text('Im Finale hat niemand gewählt.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the TV shows the memes, the votes and the winner', (
    tester,
  ) async {
    size(tester, const Size(1920, 1080));
    final (session, ids) = await party(tester, points: 10);
    Future<void> send(QuizEngineEvent event) async {
      session.send(event);
      await tester.runAsync(session.flush);
      await tester.pumpWidget(_app(TvCanvas(game: session.guestGame)));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    await send(const StartMemeRoundEvent());
    expect(find.text('Meme 1 von 3.'), findsOneWidget);
    for (var i = 0; i < 3; i++) {
      await send(const NextMemeFinaleEvent());
    }
    for (var number = 1; number <= 3; number++) {
      expect(find.text('Meme $number'), findsOneWidget);
    }
    expect(find.text('0 Stimmen'), findsOneWidget);
    await send(VoteMemeFinaleEvent(playerId: ids[0], authorId: ids[1]));
    expect(find.text('1 Stimme'), findsOneWidget);
    await send(VoteMemeFinaleEvent(playerId: ids[2], authorId: ids[1]));
    await send(const NextMemeFinaleEvent());
    expect(find.text('Das ist das Meme des Abends!'), findsOneWidget);
    expect(find.text('1. Person 2'), findsOneWidget);
    expect(find.text('2 Stimmen'), findsOneWidget);
    // No meme without a vote on the big screen.
    expect(find.textContaining('2. Person'), findsNothing);
    expect(_key('tv-meme-finale-points'), findsOneWidget);
    await send(const StartMemeRoundEvent());
    expect(
      find.text('Meme des Abends: Person 2 (Stimmen im Finale: 2)'),
      findsOneWidget,
    );
    expect(
      find.text('Das Meme des Abends und die besten jeder Runde'),
      findsOneWidget,
    );
  });

  testWidgets('ten memes fit on the TV, more become a counter', (tester) async {
    size(tester, const Size(1920, 1080));
    Future<void> vote(int players) async {
      final (session, ids) = await party(tester, players: players);
      session.send(const StartMemeRoundEvent());
      for (var i = 0; i < players; i++) {
        session.send(const NextMemeFinaleEvent());
      }
      session.send(VoteMemeFinaleEvent(playerId: ids[0], authorId: ids[1]));
      await tester.runAsync(session.flush);
      await tester.pumpWidget(_app(TvCanvas(game: session.guestGame)));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    await vote(10);
    expect(find.text('Meme 10'), findsOneWidget);
    await vote(11);
    expect(find.text('Meme 1'), findsNothing);
    expect(_key('tv-meme-progress'), findsOneWidget);
  });
}
