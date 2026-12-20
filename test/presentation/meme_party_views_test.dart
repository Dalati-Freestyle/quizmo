/// Meme-Party (#116) in the preview: the same player view, host panels and
/// TV stage as a real game, rendered from the meme library of the device.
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
import 'package:quizmo/presentation/common/quizmo_theme.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:quizmo/presentation/memes/meme_box_controls.dart';
import 'package:quizmo/presentation/memes/meme_host.dart';
import 'package:quizmo/presentation/memes/meme_library_access.dart';
import 'package:quizmo/presentation/memes/meme_look.dart';
import 'package:quizmo/presentation/memes/meme_player_view.dart';
import 'package:quizmo/presentation/memes/meme_template_review.dart';
import 'package:quizmo/presentation/memes/meme_view.dart';
import 'package:quizmo/presentation/player/player_page.dart';
import 'package:quizmo/presentation/player/player_session_cubit.dart';
import 'package:quizmo/presentation/quizmaster/game_sections.dart';
import 'package:quizmo/presentation/quizmaster/layout/dashboard_layout.dart';
import 'package:quizmo/presentation/spectator/tv_canvas.dart';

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

void main() {
  late MemeLibrary library;
  late MemeSet set;
  late Quiz quiz;

  setUp(() async {
    final access = MemeLibraryAccess(MemeLibraryRepository.memory());
    MemeLibraryAccess.use(access);
    var (lib, created) = const MemeLibrary().createSet('classic');
    lib = lib.addToSet(created.id, [
      for (var i = 0; i < 4; i++) _template(80 + i),
    ]);
    library = await access.update((_) => lib);
    set = library.sets[created.id]!;
    quiz = Quiz(
      id: 'memes',
      name: 'Memes',
      description: 'd',
      category: 'c',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
      format: MemeFormat(sets: [set.ref], rounds: 1, writeSeconds: 0),
    );
  });

  test('the host builds the lobby state from the library', () {
    final state = memeStateFor(quiz, library)!;
    expect(state.templates, hasLength(4));
    expect(state.templates.values.every((t) => t.asset.data == null), isTrue);
    expect(
      memeStateFor(quiz.copyWith(format: const StandardFormat()), library),
      isNull,
    );
  });

  test('text shrinks with its length and never overflows', () {
    const style = TextStyle(fontWeight: FontWeight.w900);
    final short = fitMemeFontSize('Hi', const Size(200, 60), style: style);
    final long = fitMemeFontSize(
      'Ein sehr langer Text, der in das kleine Feld passen muss',
      const Size(200, 60),
      style: style,
    );
    expect(short, greaterThan(long));
    expect(long, greaterThanOrEqualTo(4));
  });

  testWidgets('a round in the preview: caption, rate, result', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final session = PreviewSession(quiz, meme: memeStateFor(quiz, library));
    addTearDown(session.close);
    final anna = session.addParticipant(name: 'Anna');
    final ben = session.addParticipant(name: 'Ben');
    await tester.runAsync(session.flush);
    final player = PlayerSessionCubit.local(
      playerId: anna,
      initialGame: session.guestGameFor(anna),
      snapshots: session.guestSnapshotsFor(anna),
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
    await tester.pumpAndSettle();

    session.send(const StartGameEvent());
    session.send(const StartMemeRoundEvent());
    await tester.runAsync(session.flush);
    await tester.pumpAndSettle();
    expect(find.byType(MemePlayerView), findsOneWidget);
    expect(find.byKey(const ValueKey('meme-submit')), findsOneWidget);
    // The reroll stands above the picture, far from "Meme abgeben" (#145).
    final preview = tester.getRect(
      find.byKey(const ValueKey('meme-editor-preview')),
    );
    final reroll = tester.getRect(find.byKey(const ValueKey('meme-reroll')));
    // Above the template, never on it (#145): it covers no part of the
    // picture.
    expect(preview.overlaps(reroll), isFalse);
    expect(reroll.bottom, lessThanOrEqualTo(preview.top));
    expect(
      reroll.bottom,
      lessThan(tester.getRect(find.byKey(const ValueKey('meme-submit'))).top),
    );

    await tester.enterText(find.byKey(const ValueKey('meme-text-0')), 'Oben');
    await tester.tap(find.byKey(const ValueKey('meme-submit')));
    await tester.runAsync(session.flush);
    await tester.pumpAndSettle();
    final game = session.engine.state.game;
    expect(game.meme!.entries[anna]!.texts.first, 'Oben');

    // Ben hands in through the engine; the vote starts.
    session.send(
      SubmitMemeEvent(
        playerId: ben,
        entry: MemeEntry(imageId: game.meme!.assignments[ben]!),
      ),
    );
    await tester.runAsync(session.flush);
    await tester.pumpAndSettle();
    expect(session.engine.state.game.meme!.phase, MemePhase.voting);
    final ownOnStage = session.engine.state.game.meme!.currentAuthorId == anna;
    expect(
      find.byKey(const ValueKey('meme-own')),
      ownOnStage ? findsOneWidget : findsNothing,
    );
    expect(
      find.byKey(const ValueKey('meme-vote-like')),
      ownOnStage ? findsNothing : findsOneWidget,
    );
    // The host moves on by hand, so the pause cannot end in a slow run.
    session.send(const SetMemeManualVotingEvent(true));
    if (ownOnStage) {
      session.send(const NextMemeEvent(votingIndex: 0));
    }
    await tester.runAsync(session.flush);
    await tester.pumpAndSettle();
    // The rating shows at once and is confirmed; Anna is the only voter,
    // so the vote is done and the meme stays for its pause (#136, #137).
    await tester.tap(find.byKey(const ValueKey('meme-vote-like')));
    await tester.pump();
    expect(find.byKey(const ValueKey('meme-vote-feedback')), findsOneWidget);
    await tester.runAsync(session.flush);
    await tester.pumpAndSettle();
    expect(find.text('Your rating has arrived.'), findsOneWidget);
    expect(find.byKey(const ValueKey('meme-votes-complete')), findsOneWidget);

    // The TV of the preview shows the meme on stage.
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        home: Scaffold(body: TvCanvas(game: session.guestGame)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tv-meme-stage')), findsOneWidget);
    expect(find.byType(MemeView), findsOneWidget);
    // The Meme-Party has its own quiet look: no circus decoration, and the
    // lit colour is the accent of the look instead of the marquee gold.
    final stage = tester.element(find.byKey(const ValueKey('tv-meme-stage')));
    final colors = QuizmoColors.of(stage);
    expect(MemeLook.active(stage), isTrue);
    expect(colors.decorated, isFalse);
    expect(colors.marquee, Theme.of(stage).colorScheme.primary);
    expect(colors.marquee, isNot(kQuizmoSeed));
  });

  testWidgets('host sections show the meme panels instead of questions', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final session = PreviewSession(quiz, meme: memeStateFor(quiz, library));
    addTearDown(session.close);
    session.addParticipant(name: 'Anna');
    await tester.runAsync(session.flush);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        home: Scaffold(
          body: Builder(
            builder: (context) {
              final sections = buildGameSections(
                context,
                engine: session.engine,
                engineState: session.engine.state,
                quizName: quiz.name,
              );
              return ListView(
                children: [
                  sections[DashboardSection.liveRound]!,
                  sections[DashboardSection.questions]!,
                ],
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(MemeHostPanel), findsOneWidget);
    expect(find.byType(MemeHostSettings), findsOneWidget);
    expect(find.byKey(const ValueKey('meme-start-round')), findsOneWidget);
  });

  testWidgets('new snapshots keep the scroll position of the player view', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final session = PreviewSession(quiz, meme: memeStateFor(quiz, library));
    addTearDown(session.close);
    final anna = session.addParticipant(name: 'Anna');
    final ben = session.addParticipant(name: 'Ben');
    session.send(const StartGameEvent());
    session.send(const StartMemeRoundEvent());
    await tester.runAsync(session.flush);
    final player = PlayerSessionCubit.local(
      playerId: anna,
      initialGame: session.guestGameFor(anna),
      snapshots: session.guestSnapshotsFor(anna),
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
    await tester.pumpAndSettle();
    final list = find.descendant(
      of: find.byType(MemePlayerView),
      matching: find.byType(Scrollable),
    );
    await tester.drag(list.first, const Offset(0, -200));
    await tester.pumpAndSettle();
    final offset = tester.state<ScrollableState>(list.first).position.pixels;
    expect(offset, greaterThan(0));

    // Other players' moves bring new snapshots.
    for (var i = 0; i < 3; i++) {
      session.send(RerollMemeEvent(ben));
      await tester.runAsync(session.flush);
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(tester.state<ScrollableState>(list.first).position.pixels, offset);
    }
  });

  testWidgets('a rebuilt view keeps the texts and own extra boxes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final session = PreviewSession(quiz, meme: memeStateFor(quiz, library));
    addTearDown(session.close);
    final anna = session.addParticipant(name: 'Anna');
    session.addParticipant(name: 'Ben');
    session.send(const StartGameEvent());
    session.send(const StartMemeRoundEvent());
    await tester.runAsync(session.flush);
    final player = PlayerSessionCubit.local(
      playerId: anna,
      initialGame: session.guestGameFor(anna),
      snapshots: session.guestSnapshotsFor(anna),
      send: session.send,
      now: () => session.clock.nowMicros,
    );
    addTearDown(player.close);
    Widget board() => MaterialApp(
      localizationsDelegates: const [AppLocalizations.delegate],
      home: Scaffold(
        body: BlocProvider.value(
          value: player,
          child: const LocalPlayerBoard(),
        ),
      ),
    );
    await tester.pumpWidget(board());
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('meme-text-0')), 'Oben');
    await tester.tap(find.byKey(const ValueKey('meme-add-extra')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('meme-extra-0')),
        matching: find.byType(TextField),
      ),
      'Extra',
    );
    await tester.pumpAndSettle();

    // The view goes away (e.g. a reconnect) and comes back.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(board());
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('meme-text-0')))
          .controller!
          .text,
      'Oben',
    );
    expect(find.byKey(const ValueKey('meme-extra-0')), findsOneWidget);
    expect(
      tester
          .widget<TextField>(
            find.descendant(
              of: find.byKey(const ValueKey('meme-extra-0')),
              matching: find.byType(TextField),
            ),
          )
          .controller!
          .text,
      'Extra',
    );
  });

  testWidgets('the player rates the template and proposes own boxes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final session = PreviewSession(quiz, meme: memeStateFor(quiz, library));
    addTearDown(session.close);
    final anna = session.addParticipant(name: 'Anna');
    session.addParticipant(name: 'Ben');
    session.send(const StartGameEvent());
    session.send(const StartMemeRoundEvent());
    await tester.runAsync(session.flush);
    final player = PlayerSessionCubit.local(
      playerId: anna,
      initialGame: session.guestGameFor(anna),
      snapshots: session.guestSnapshotsFor(anna),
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
    await tester.pumpAndSettle();
    MemeState meme() => session.engine.state.game.meme!;
    final image = meme().assignments[anna]!;

    await tester.tap(find.byKey(const ValueKey('meme-template-bad')));
    await tester.runAsync(session.flush);
    await tester.pumpAndSettle();
    expect(meme().templateVerdicts[image], {anna: MemeTemplateVerdict.bad});
    expect(
      tester
          .widget<ChoiceChip>(find.byKey(const ValueKey('meme-template-bad')))
          .selected,
      isTrue,
    );

    // The offer to propose boxes comes with an own text.
    await tester.tap(find.byKey(const ValueKey('meme-add-extra')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('meme-extra-0')),
        matching: find.byType(TextField),
      ),
      'Extra',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('meme-suggest-boxes')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('meme-submit')));
    await tester.runAsync(session.flush);
    await tester.pumpAndSettle();
    final suggestion = meme().suggestionsFor(image).single;
    expect(suggestion.playerId, anna);
    // The template's boxes plus the own ones (a caption kept from another
    // test of this file may add one more).
    expect(suggestion.boxes.length, greaterThan(MemeTextBox.classic.length));
    expect(suggestion.boxes.take(2), MemeTextBox.classic);
  });

  testWidgets('a player crops the template and suggests the crop (#214)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final session = PreviewSession(quiz, meme: memeStateFor(quiz, library));
    addTearDown(session.close);
    final anna = session.addParticipant(name: 'Anna');
    session.addParticipant(name: 'Ben');
    session.send(const StartGameEvent());
    session.send(const StartMemeRoundEvent());
    await tester.runAsync(session.flush);
    final player = PlayerSessionCubit.local(
      playerId: anna,
      initialGame: session.guestGameFor(anna),
      snapshots: session.guestSnapshotsFor(anna),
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
    await tester.pumpAndSettle();
    Finder key(String value) => find.byKey(ValueKey(value));
    final whole = tester.getSize(key('meme-editor-preview'));

    // Cancelled: nothing changes.
    await tester.tap(key('meme-crop'));
    await tester.pumpAndSettle();
    final picture = tester.getRect(key('meme-crop-picture'));
    expect(key('meme-submit'), findsNothing);
    await tester.drag(key('meme-crop-top-left'), Offset(picture.width / 2, 0));
    await tester.pumpAndSettle();
    await tester.tap(key('meme-crop-cancel'));
    await tester.pumpAndSettle();
    expect(tester.getSize(key('meme-editor-preview')), whole);

    // The right half, taken.
    await tester.tap(key('meme-crop'));
    await tester.pumpAndSettle();
    final drag = await tester.startGesture(
      tester.getCenter(key('meme-crop-top-left')),
    );
    await drag.moveBy(Offset(picture.width / 2, 0));
    await drag.up();
    await tester.pumpAndSettle();
    await tester.tap(key('meme-crop-done'));
    await tester.pumpAndSettle();
    final cropped = tester.getSize(key('meme-editor-preview'));
    expect(
      cropped.aspectRatio,
      closeTo(whole.aspectRatio / 2, whole.aspectRatio / 50),
    );

    await tester.enterText(key('meme-text-0'), 'Oben');
    await tester.pumpAndSettle();
    await tester.tap(key('meme-suggest-boxes'));
    await tester.pumpAndSettle();
    await tester.tap(key('meme-submit'));
    await tester.runAsync(session.flush);
    await tester.pumpAndSettle();
    final meme = session.engine.state.game.meme!;
    final crop = meme.entries[anna]!.crop!;
    expect(crop.left, closeTo(0.5, 0.02));
    expect(crop.right, 1);
    final suggestion = meme.boxSuggestions.single;
    expect(suggestion.crop, crop);
    expect(suggestion.boxes.take(2), MemeTextBox.classic);
  });

  testWidgets('an own text takes the same colours as in the creator (#218)', (
    tester,
  ) async {
    late StateSetter rebuild;
    var box = const MemeTextBox(
      left: 0.3,
      top: 0.4,
      right: 0.7,
      bottom: 0.55,
      whiteBackground: true,
      style: MemeTextStyle.plainDark,
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              rebuild = setState;
              return MemeStyleChips(
                box: box,
                onChanged: (next) => setState(() => box = next),
              );
            },
          ),
        ),
      ),
    );
    Finder chip(MemeTextStyle style) =>
        find.byKey(ValueKey('meme-style-${style.name}'));
    // On the white box only black can be read, so nothing else is offered.
    await tester.tap(chip(MemeTextStyle.plainLight), warnIfMissed: false);
    await tester.pump();
    expect(box.style, MemeTextStyle.plainDark);
    expect(
      tester.widget<ChoiceChip>(chip(MemeTextStyle.plainDark)).selected,
      isTrue,
    );
    rebuild(() => box = box.copyWith(whiteBackground: false));
    await tester.pump();
    await tester.tap(chip(MemeTextStyle.plainDark));
    await tester.pump();
    for (final style in [MemeTextStyle.plainLight, MemeTextStyle.outline]) {
      await tester.tap(chip(style));
      await tester.pump();
      expect(box.style, style);
    }
  });

  testWidgets('template boxes can be removed, own boxes take any format', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final session = PreviewSession(quiz, meme: memeStateFor(quiz, library));
    addTearDown(session.close);
    final anna = session.addParticipant(name: 'Anna');
    session.addParticipant(name: 'Ben');
    session.addParticipant(name: 'Cleo');
    session.send(const StartGameEvent());
    session.send(const StartMemeRoundEvent());
    await tester.runAsync(session.flush);
    final player = PlayerSessionCubit.local(
      playerId: anna,
      initialGame: session.guestGameFor(anna),
      snapshots: session.guestSnapshotsFor(anna),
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
    await tester.pumpAndSettle();
    MemeState meme() => session.engine.state.game.meme!;
    final image = meme().assignments[anna]!;

    // The lower box leaves the meme and can come back.
    await tester.tap(find.byKey(const ValueKey('meme-remove-box-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('meme-text-1')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('meme-restore-box-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('meme-text-1')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('meme-remove-box-1')));
    await tester.pumpAndSettle();

    // An own box gets wider without getting higher.
    if (find.byKey(const ValueKey('meme-extra-0')).evaluate().isEmpty) {
      await tester.tap(find.byKey(const ValueKey('meme-add-extra')));
      await tester.pumpAndSettle();
      expect(find.byType(MemeStyleChips), findsOneWidget);
    }
    Rect extraRect() =>
        tester.getRect(find.byKey(const ValueKey('meme-extra-box-0')));
    final before = extraRect();
    await tester.tap(find.byKey(const ValueKey('meme-extra-wider-0')));
    await tester.pumpAndSettle();
    expect(extraRect().width, greaterThan(before.width));
    expect(extraRect().height, closeTo(before.height, 0.5));
    // The handle of the selected box changes the height on its own.
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('meme-extra-0')),
        matching: find.byType(TextField),
      ),
    );
    await tester.pumpAndSettle();
    // On a phone, where the page is longer than the screen.
    tester.view.physicalSize = const Size(400, 600);
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('meme-extra-resize-0')),
    );
    await tester.pumpAndSettle();
    final grown = extraRect();
    // In steps like a finger: the page must not scroll along.
    Future<void> touchDrag(Finder target, double dy) async {
      final finger = await tester.startGesture(tester.getCenter(target));
      for (var step = 0; step < 10; step++) {
        await finger.moveBy(Offset(0, dy / 10));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await finger.up();
      await tester.pumpAndSettle();
    }

    await touchDrag(find.byKey(const ValueKey('meme-extra-resize-0')), 40);
    expect(extraRect().top, closeTo(grown.top, 0.5));
    expect(extraRect().height, closeTo(grown.height + 40, 1));
    await touchDrag(find.byKey(const ValueKey('meme-extra-resize-0')), -40);
    expect(extraRect().top, closeTo(grown.top, 0.5));
    await touchDrag(find.byKey(const ValueKey('meme-extra-resize-0')), 20);
    expect(extraRect().height, greaterThan(grown.height));
    expect(extraRect().width, closeTo(grown.width, 0.5));
    tester.view.physicalSize = const Size(1200, 2400);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('meme-extra-0')),
        matching: find.byType(TextField),
      ),
      'Breit',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('meme-suggest-boxes')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('meme-submit')));
    await tester.runAsync(session.flush);
    await tester.pumpAndSettle();
    expect(meme().entries[anna]!.removedBoxes, {1});
    // The suggestion takes the removed box away.
    final suggestion = meme().suggestionsFor(image).single;
    expect(suggestion.boxes.first, MemeTextBox.classic.first);
    expect(suggestion.boxes, isNot(contains(MemeTextBox.classic[1])));
  });

  testWidgets('the host reviews templates and applies a box suggestion', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final session = PreviewSession(quiz, meme: memeStateFor(quiz, library));
    addTearDown(session.close);
    final anna = session.addParticipant(name: 'Anna');
    final ben = session.addParticipant(name: 'Ben');
    session.send(const StartGameEvent());
    session.send(const StartMemeRoundEvent());
    await tester.runAsync(session.flush);
    MemeState meme() => session.engine.state.game.meme!;
    final image = meme().assignments[anna]!;
    const extra = MemeTextBox(left: 0.2, top: 0.4, right: 0.8, bottom: 0.6);
    session
      ..send(
        RateMemeTemplateEvent(
          playerId: anna,
          imageId: image,
          verdict: MemeTemplateVerdict.bad,
        ),
      )
      ..send(
        SubmitMemeEvent(
          playerId: anna,
          entry: MemeEntry(
            imageId: image,
            extras: const [MemeExtraText(box: extra, text: 'x')],
          ),
          suggestBoxes: true,
        ),
      )
      ..send(
        SubmitMemeEvent(
          playerId: ben,
          entry: MemeEntry(imageId: meme().assignments[ben]!),
        ),
      )
      ..send(const NextMemeEvent(votingIndex: 0))
      ..send(const NextMemeEvent(votingIndex: 1));
    await tester.runAsync(session.flush);
    expect(meme().phase, MemePhase.roundResult);

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        home: MemeTemplateReviewPage(engine: session.engine),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(MemeBoxesPreview), findsNWidgets(4));
    await tester.tap(
      find.byKey(const ValueKey('meme-review-filter-badlyRated')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(MemeBoxesPreview), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('meme-review-filter-suggestions')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('meme-review-$image')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('meme-suggestion-apply-$anna')));
    await tester.runAsync(() async {
      await MemeLibraryAccess.instance.load();
      await session.flush();
    });
    await tester.pumpAndSettle();
    expect(meme().templates[image]!.boxes, [...MemeTextBox.classic, extra]);
    expect(meme().boxSuggestions, isEmpty);
    expect(MemeLibraryAccess.instance.library.value!.images[image]!.boxes, [
      ...MemeTextBox.classic,
      extra,
    ]);
  });
}
