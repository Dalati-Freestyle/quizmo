/// "Wer war's?" on the screens: guessing on the phone, whom the host waits
/// for, what the TV shows, and the answer with the result of the round.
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
import 'package:quizmo/presentation/player/player_page.dart';
import 'package:quizmo/presentation/player/player_session_cubit.dart';
import 'package:quizmo/presentation/spectator/tv_canvas.dart';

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
  late PreviewSession session;
  late List<String> ids;

  setUp(() async {
    MemePartyStore.use(MemePartyStore());
    addTearDown(() => MemePartyStore.use(MemePartyStore()));
    MemeServerAccess.use(MemeServerAccess(null));
    final access = MemeLibraryAccess(MemeLibraryRepository.memory());
    MemeLibraryAccess.use(access);
    var (lib, created) = const MemeLibrary().createSet('classic');
    lib = lib.addToSet(created.id, [
      for (var i = 0; i < 6; i++)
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

  /// A party in its first vote.
  Future<void> party(
    WidgetTester tester, {
    int players = 4,
    bool guess = true,
    String Function(int i)? name,
  }) async {
    MemePartyStore.instance.choice = (
      rerollBonus: false,
      guess: guess,
      finale: false,
      finalePoints: 0,
    );
    session = PreviewSession(quiz, meme: memeStateFor(quiz, library));
    addTearDown(session.close);
    ids = [
      for (var i = 1; i <= players; i++)
        session.addParticipant(name: name?.call(i) ?? 'Person $i'),
    ];
    // Nothing moves on by itself while a test looks at the screen.
    await send(tester, const SetMemeManualVotingEvent(true));
    await send(tester, const StartGameEvent());
    await send(tester, const StartMemeRoundEvent());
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
    expect(meme().phase, MemePhase.voting);
  }

  Widget phone(String id, {void Function(QuizEngineEvent)? sends}) {
    final cubit = PlayerSessionCubit.local(
      playerId: id,
      initialGame: session.guestGameFor(id),
      snapshots: session.guestSnapshotsFor(id),
      send: sends ?? session.send,
      now: () => session.clock.nowMicros,
    );
    addTearDown(cubit.close);
    return _app(
      BlocProvider.value(value: cubit, child: const LocalPlayerBoard()),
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
    await tester.tap(_key(key));
    await tester.runAsync(session.flush);
    await tester.pumpAndSettle();
  }

  /// Everybody rates the meme on stage; [right] know its author, the others
  /// have no idea.
  Future<void> play(WidgetTester tester, {Set<String> right = const {}}) async {
    final index = meme().votingIndex;
    final author = meme().currentAuthorId!;
    for (final id in ids) {
      if (id == author) continue;
      session
        ..send(
          RateMemeEvent(playerId: id, votingIndex: index, vote: MemeVote.like),
        )
        ..send(
          GuessMemeAuthorEvent(
            playerId: id,
            votingIndex: index,
            authorId: right.contains(id) ? author : '',
          ),
        );
    }
    await send(tester, NextMemeEvent(votingIndex: index));
  }

  String text(WidgetTester tester, String key) =>
      tester.widget<Text>(_key(key)).data!;

  testWidgets('the phone: rate, guess, change it, and the answer', (
    tester,
  ) async {
    size(tester, const Size(360, 740));
    await party(tester);
    final author = meme().currentAuthorId!;
    final me = ids.firstWhere((id) => id != author);
    await tester.pumpWidget(phone(me));
    await tester.pumpAndSettle();
    expect(find.text('Bewertet Meme 1 von 4.'), findsOneWidget);
    expect(find.text("Wer war's?"), findsOneWidget);
    // Everybody but the player, and "no idea".
    expect(
      find.descendant(
        of: _key('meme-guess'),
        matching: find.byType(ChoiceChip),
      ),
      findsNWidgets(4),
    );
    expect(_key('meme-guess-$me'), findsNothing);

    await tap(tester, 'meme-vote-like');
    expect(
      text(tester, 'meme-vote-feedback'),
      'Deine Bewertung ist angekommen. Jetzt fehlt noch dein Tipp.',
    );
    bool on(String key) => tester.widget<ChoiceChip>(_key(key)).selected;
    await tap(tester, 'meme-guess-none');
    expect(on('meme-guess-none'), isTrue);
    expect(
      text(tester, 'meme-vote-feedback'),
      'Bewertung und Tipp sind angekommen.',
    );
    await tap(tester, 'meme-guess-$author');
    expect(on('meme-guess-none'), isFalse);
    expect(on('meme-guess-$author'), isTrue);
    expect(meme().guesses[author], {me: author});

    // The next meme starts without a guess.
    await send(tester, const NextMemeEvent(votingIndex: 0));
    if (meme().currentAuthorId == me) {
      await send(tester, const NextMemeEvent(votingIndex: 1));
    }
    expect(_key('meme-vote-feedback'), findsNothing);
    await tap(tester, 'meme-guess-none');
    expect(
      text(tester, 'meme-vote-feedback'),
      'Dein Tipp ist angekommen. Jetzt fehlt noch deine Bewertung.',
    );
    while (meme().phase == MemePhase.voting) {
      await play(tester);
    }
    expect(
      text(tester, 'meme-guess-summary'),
      "Wer war's? 1 von 3 richtig, +1 Punkt.",
    );
    final name = session.engine.state.game.players[me]!.name;
    await tester.scrollUntilVisible(
      find.text('Erraten von $name'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('the guess shows before the host has it', (tester) async {
    size(tester, const Size(360, 740));
    await party(tester);
    final me = ids.firstWhere((id) => id != meme().currentAuthorId);
    final sent = <QuizEngineEvent>[];
    await tester.pumpWidget(phone(me, sends: sent.add));
    await tester.pumpAndSettle();
    sent.clear();
    await tap(tester, 'meme-guess-none');
    expect(sent, [
      GuessMemeAuthorEvent(playerId: me, votingIndex: 0, authorId: ''),
    ]);
    expect(tester.widget<ChoiceChip>(_key('meme-guess-none')).selected, isTrue);
    expect(text(tester, 'meme-vote-feedback'), 'Dein Tipp wird gesendet …');
  });

  testWidgets('the own meme: nothing to guess, and a hint to keep quiet', (
    tester,
  ) async {
    size(tester, const Size(360, 740));
    await party(tester);
    await tester.pumpWidget(phone(meme().currentAuthorId!));
    await tester.pumpAndSettle();
    expect(_key('meme-guess'), findsNothing);
    expect(
      text(tester, 'meme-own'),
      'Das ist dein Meme. Lass dir nichts anmerken: Die anderen raten gerade, '
      'von wem es ist.',
    );
  });

  testWidgets('a guess that came too late says so', (tester) async {
    size(tester, const Size(360, 740));
    await party(tester);
    final me = ids.firstWhere((id) => id != meme().currentAuthorId);
    await tester.pumpWidget(phone(me));
    await tester.pumpAndSettle();
    await tap(tester, 'meme-vote-like');
    // The host moves on before the guess arrives.
    session.send(const NextMemeEvent(votingIndex: 0));
    await tester.ensureVisible(_key('meme-guess-none'));
    await tester.tap(_key('meme-guess-none'));
    await tester.runAsync(session.flush);
    await tester.pump();
    await tester.pump();
    expect(
      find.text('Dein Tipp kam zu spät und zählt nicht mehr.'),
      findsOneWidget,
    );
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('without it, or with two players, the vote stays as it was', (
    tester,
  ) async {
    size(tester, const Size(360, 740));
    for (final (players, guess) in [(4, false), (2, true)]) {
      await party(tester, players: players, guess: guess);
      final me = ids.firstWhere((id) => id != meme().currentAuthorId);
      await tester.pumpWidget(phone(me));
      await tester.pumpAndSettle();
      expect(_key('meme-guess'), findsNothing);
      expect(find.text('Bewertet Meme 1 von $players.'), findsOneWidget);
      await tap(tester, 'meme-vote-like');
      expect(
        text(tester, 'meme-vote-feedback'),
        'Deine Bewertung ist angekommen.',
      );
      await tester.pumpWidget(const SizedBox());
      while (meme().phase == MemePhase.voting) {
        await send(tester, NextMemeEvent(votingIndex: meme().votingIndex));
      }
      await tester.pumpWidget(phone(me));
      await tester.pumpAndSettle();
      expect(_key('meme-guess-summary'), findsNothing);
      expect(find.byType(MemeGuessLine), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a big room with long names on a small phone', (tester) async {
    size(tester, const Size(320, 640));
    await party(
      tester,
      players: 6,
      name: (i) => 'Maximiliane Donaudampfschifffahrtsgesellschaft $i',
    );
    final me = ids.firstWhere((id) => id != meme().currentAuthorId);
    await tester.pumpWidget(phone(me));
    await tester.pumpAndSettle();
    await tester.ensureVisible(_key('meme-guess-none'));
    expect(tester.takeException(), isNull);
    expect(tester.getSize(_key('meme-guess-none')).height, 48);
  });

  testWidgets('screen readers hear which name is chosen', (tester) async {
    size(tester, const Size(360, 2000));
    final handle = tester.ensureSemantics();
    await party(tester);
    final me = ids.firstWhere((id) => id != meme().currentAuthorId);
    final other = ids.lastWhere((id) => id != me);
    await tester.pumpWidget(phone(me));
    await tester.pumpAndSettle();
    final name = session.engine.state.game.players[other]!.name;
    Matcher chip({required bool selected}) => isSemantics(
      label: name,
      isSelected: selected,
      isFocusable: true,
      hasTapAction: true,
    );
    expect(find.semantics.byLabel(name), findsOneWidget);
    expect(
      tester.getSemantics(_key('meme-guess-$other')),
      chip(selected: false),
    );
    await tap(tester, 'meme-guess-$other');
    expect(
      tester.getSemantics(_key('meme-guess-$other')),
      chip(selected: true),
    );
    handle.dispose();
  });

  testWidgets('the host sees whose guess is missing and changes the points', (
    tester,
  ) async {
    size(tester, const Size(1000, 3200));
    await party(tester);
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    String nameOf(String id) => session.engine.state.game.players[id]!.name;
    final [a, b, c] = [
      for (final id in ids)
        if (id != meme().currentAuthorId) id,
    ];
    for (final id in [a, b, c]) {
      session.send(
        RateMemeEvent(playerId: id, votingIndex: 0, vote: MemeVote.like),
      );
    }
    await send(
      tester,
      GuessMemeAuthorEvent(playerId: b, votingIndex: 0, authorId: ''),
    );
    expect(
      find.text('Es fehlen noch: ${nameOf(a)}, ${nameOf(c)}'),
      findsOneWidget,
    );
    // Locked during a vote, and it says so.
    expect(tester.widget<SwitchListTile>(_key('meme-guess')).onChanged, isNull);
    expect(
      find.text('Lässt sich nach dieser Bewertung wieder ändern.'),
      findsOneWidget,
    );
    while (meme().phase == MemePhase.voting) {
      await play(tester, right: ids.toSet());
    }
    // Three knew each of them.
    expect(find.textContaining('Erraten von Person'), findsNWidgets(4));

    await tester.enterText(_key('meme-guess-points-1'), '3');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.runAsync(session.flush);
    await tester.pumpAndSettle();
    expect(meme().guessPoints, 3);
    await tap(tester, 'meme-guess');
    expect(meme().playsGuess, isFalse);
    expect(_key('meme-guess-points-3'), findsNothing);
  });

  testWidgets('the TV: counts guesses, then says who knew it', (tester) async {
    size(tester, const Size(1920, 1080));
    await party(tester, players: 6);
    Future<void> show() async {
      await tester.pumpWidget(_app(TvCanvas(game: session.guestGame)));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    final others = [
      for (final id in ids)
        if (id != meme().currentAuthorId) id,
    ];
    session.send(
      RateMemeEvent(
        playerId: others[0],
        votingIndex: 0,
        vote: MemeVote.neutral,
      ),
    );
    for (final id in others.take(2)) {
      await send(
        tester,
        GuessMemeAuthorEvent(
          playerId: id,
          votingIndex: 0,
          authorId: meme().currentAuthorId!,
        ),
      );
    }
    await show();
    expect(find.text("Bewertet Meme 1 von 6. Wer war's?"), findsOneWidget);
    expect(find.text('1 Bewertungen · 2 Tipps'), findsOneWidget);
    // Nobody who guessed right gives the author away.
    expect(find.textContaining('Erraten'), findsNothing);
    while (meme().phase == MemePhase.voting) {
      final author = meme().currentAuthorId;
      await play(
        tester,
        right: author == ids[0]
            ? ids.toSet()
            : author == ids[1]
            ? {ids[0], ids[2]}
            : const {},
      );
    }
    await show();
    expect(find.text('Erraten von 5 Personen'), findsOneWidget);
    expect(find.text('Erraten von Person 1, Person 3'), findsOneWidget);
    expect(find.text('Niemand hat es erraten'), findsWidgets);
    for (final line in tester.widgetList<Text>(
      find.descendant(
        of: find.byType(MemeGuessLine),
        matching: find.byType(Text),
      ),
    )) {
      expect(line.style!.fontSize, greaterThanOrEqualTo(22));
    }
  });
}
