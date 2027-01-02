/// Meme sets that live on the server (#116): the host picks them without
/// holding them, and player, TV and host load the one picture they show by
/// id through the store, never a whole set.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/core/data/quiz_repository.dart';
import 'package:quizmo/core/data/meme_set_sync.dart';
import 'package:quizmo/presentation/memes/meme_set_sync.dart';
import 'package:quizmo/core/crypto/media_vault.dart';
import 'package:quizmo/core/data/meme_library_repository.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/meme_server_store.dart';
import 'package:quizmo/core/simulation/preview_session.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:quizmo/presentation/memes/meme_host.dart';
import 'package:quizmo/presentation/memes/meme_library_access.dart';
import 'package:quizmo/presentation/memes/meme_player_view.dart';
import 'package:quizmo/presentation/memes/meme_server_access.dart';
import 'package:quizmo/presentation/memes/meme_set_picker.dart';
import 'package:quizmo/presentation/memes/meme_template_review.dart';
import 'package:quizmo/presentation/memes/meme_tv_stage.dart';
import 'package:quizmo/presentation/memes/meme_view.dart';
import 'package:quizmo/presentation/player/player_page.dart';
import 'package:quizmo/presentation/player/player_session_cubit.dart';
import 'package:quizmo/presentation/quizmaster/game_sections.dart';
import 'package:quizmo/presentation/quizmaster/layout/dashboard_layout.dart';
import 'package:quizmo/presentation/spectator/tv_canvas.dart';

MemeImage _picture(int width) => MemeImage(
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

/// A server's meme store in memory that records what it is asked for.
class _FakeStore implements MemeServerStore {
  _FakeStore(this.sets, Iterable<MemeImage> pictures)
    : _pictures = {for (final image in pictures) image.id: image.asset.bytes!};

  final List<MemeServerSet> sets;
  final Map<String, Uint8List> _pictures;
  final _memory = <String, Uint8List>{};

  /// Every picture id that was requested from the "server".
  final requested = <String>[];

  /// Every set whose templates were requested.
  final loadedSets = <String>[];

  bool offline = false;

  /// Holds back picture answers until completed.
  Completer<void>? gate;

  @override
  Future<List<MemeServerSetInfo>> catalog() async {
    if (offline) throw const MemeServerException('offline');
    return [
      for (final set in sets)
        MemeServerSetInfo(
          id: set.id,
          versionId: set.versionId,
          name: set.name,
          count: set.images.length,
        ),
    ];
  }

  @override
  Future<MemeServerSet> loadSet(String setId) async {
    loadedSets.add(setId);
    if (offline) throw const MemeServerException('offline');
    return sets.firstWhere(
      (set) => set.id == setId,
      orElse: () => throw const MemeServerException('404', statusCode: 404),
    );
  }

  @override
  Future<BlockGrant?> grantOf(MediaAsset asset, Uri server) async => null;

  @override
  Uint8List? cachedAsset(String assetId) => _memory[assetId];

  @override
  Future<Uint8List> asset(String assetId) async {
    if (_memory[assetId] case final bytes?) return bytes;
    requested.add(assetId);
    await gate?.future;
    final bytes = _pictures[assetId];
    if (offline || bytes == null) throw const MemeServerException('offline');
    return _memory[assetId] = bytes;
  }
}

final class _NoStore implements QuizLibraryStore {
  @override
  Future<String?> read() async => null;
  @override
  Future<void> write(String value) async {}
}

Widget _app(Widget home) => MaterialApp(
  localizationsDelegates: const [AppLocalizations.delegate],
  home: home,
);

void main() {
  // Loaded once for real: a font that arrives during a test asks for another
  // frame after its end.
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ensureMemeFonts);

  testWidgets('a TV without a library loads from the LAN host (#192)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    MemeLibraryAccess.use(MemeLibraryAccess(MemeLibraryRepository.memory()));
    final picture = _picture(120);
    final game = GameState(
      meme: MemeState(
        sets: const [MemeSetRef(id: 's', versionId: 'v', name: 'Set')],
        templates: {picture.id: picture.withoutData()},
        phase: MemePhase.voting,
        round: 1,
        votingOrder: const ['0'],
        entries: {'0': MemeEntry(imageId: picture.id)},
      ),
    );
    final asked = <String>[];
    Widget stage(String? credential) => MaterialApp(
      localizationsDelegates: const [AppLocalizations.delegate],
      home: Scaffold(
        body: TvMemePictures(
          host: Uri.parse('http://192.168.2.2:8080/?access=x'),
          credential: () => credential,
          child: TvMemeStage(game: game),
        ),
      ),
    );
    // A host that serves none (the relay): nothing is tried.
    await tester.pumpWidget(stage(null));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('meme-missing-template')), findsOneWidget);

    await http.runWithClient(
      () async {
        await tester.pumpWidget(stage('tv-token'));
        await tester.pumpAndSettle();
      },
      () => MockClient((request) async {
        asked.add('${request.url.path} ${request.headers['x-quizmo-tv']}');
        return http.Response.bytes(picture.asset.bytes!, 200);
      }),
    );
    expect(asked, ['/api/memes/picture/${picture.id} tv-token']);
    expect(find.byKey(const ValueKey('meme-missing-template')), findsNothing);
    expect(find.byKey(const ValueKey('meme-failed-template')), findsNothing);
  });

  late List<MemeImage> remote;
  late MemeServerSet big;
  late _FakeStore store;
  late MemeLibraryAccess libraryAccess;

  Quiz quizOf(List<MemeSetRef> sets) => Quiz(
    id: 'memes',
    name: 'Memes',
    description: 'd',
    category: 'c',
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
    format: MemeFormat(sets: sets, rounds: 1, writeSeconds: 0),
  );

  /// The party as the host starts it; this device holds no set at all.
  MemeState party(Quiz quiz, [MemeLibrary library = const MemeLibrary()]) =>
      memeStateFor(quiz, library, serverSets: {big.id: big})!;

  setUp(() {
    remote = [for (var i = 0; i < 4; i++) _picture(90 + i)];
    big = MemeServerSet(
      id: 'big',
      versionId: 'v7',
      name: 'Große Kiste',
      images: [for (final image in remote) image.withoutData()],
    );
    store = _FakeStore([big], remote);
    libraryAccess = MemeLibraryAccess(MemeLibraryRepository.memory());
    MemeLibraryAccess.use(libraryAccess);
    MemeServerAccess.use(
      MemeServerAccess(store)
        ..loadedSets['big'] = big
        ..remember([for (final image in remote) image.id]),
    );
    addTearDown(() => MemeServerAccess.use(MemeServerAccess(null)));
  });

  group('the host', () {
    // Nothing of the server is loaded before the dialog.
    setUp(() {
      MemeServerAccess.use(MemeServerAccess(store));
      // No set is kept in step, and no real file is read.
      final sync = MemeSetSync(MemeSyncRepository(_NoStore()));
      MemeSetSync.use(sync);
      addTearDown(sync.close);
    });

    Future<Quiz? Function()> openDialog(WidgetTester tester, Quiz quiz) async {
      Quiz? result;
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async =>
                    result = await prepareMemeHosting(context, quiz),
                child: const Text('host'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('host'));
      await tester.pumpAndSettle();
      return () => result;
    }

    testWidgets('hosts a set that is only on the server', (tester) async {
      // The quiz was saved with an older version of the server's set.
      final result = await openDialog(
        tester,
        quizOf(const [
          MemeSetRef(id: 'big', versionId: 'old', name: 'Große Kiste'),
        ]),
      );
      final tile = find.byKey(const ValueKey('meme-pick-server-big'));
      expect(tile, findsOneWidget);
      // Clearly a server set: the cloud, the words and its size.
      expect(
        find.descendant(of: tile, matching: find.byIcon(Icons.cloud_outlined)),
        findsOneWidget,
      );
      final context = tester.element(tile);
      expect(
        find.descendant(
          of: tile,
          matching: find.text('4 templates · Only on the server'),
        ),
        findsOneWidget,
      );
      expect(tester.widget<CheckboxListTile>(tile).value, isTrue);
      // Nothing is missing although this device holds no set.
      expect(find.byKey(const ValueKey('meme-prepare-import')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('meme-prepare-host')));
      await tester.pumpAndSettle();
      final quiz = result()!;
      // The quiz follows the version the server has now.
      expect((quiz.format as MemeFormat).sets, [big.ref]);
      expect(store.loadedSets, ['big']);

      final state = memeStateFor(quiz, const MemeLibrary())!;
      expect(state.serverSetIds, {'big'});
      expect(state.templates.keys, [for (final image in remote) image.id]);
      expect(state.templates.values.every((t) => t.asset.data == null), isTrue);
      // Choosing and hosting loads no picture.
      expect(store.requested, isEmpty);
    });

    testWidgets('chooses the sets of a party without a quiz', (tester) async {
      final result = await openDialog(tester, quizOf(const []));
      final host = find.byKey(const ValueKey('meme-prepare-host'));
      expect(tester.widget<FilledButton>(host).onPressed, isNull);
      await tester.tap(find.byKey(const ValueKey('meme-pick-server-big')));
      await tester.pumpAndSettle();
      await tester.tap(host);
      await tester.pumpAndSettle();
      expect((result()!.format as MemeFormat).sets, [big.ref]);
    });

    testWidgets('can import sets when there are none at all', (tester) async {
      store.offline = true;
      await openDialog(tester, quizOf(const []));
      expect(find.byKey(const ValueKey('meme-prepare-import')), findsOneWidget);
    });

    testWidgets('adds a server set to a local one', (tester) async {
      var (library, set) = const MemeLibrary().createSet('classic');
      library = library.addToSet(set.id, [_picture(80)]);
      await tester.runAsync(() => libraryAccess.update((_) => library));
      final local = library.sets[set.id]!;
      final result = await openDialog(tester, quizOf([local.ref]));
      expect(find.byKey(ValueKey('meme-pick-${local.id}')), findsOneWidget);
      final server = find.byKey(const ValueKey('meme-pick-server-big'));
      expect(tester.widget<CheckboxListTile>(server).value, isFalse);
      await tester.tap(server);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('meme-prepare-host')));
      await tester.pumpAndSettle();
      final quiz = result()!;
      expect((quiz.format as MemeFormat).sets, [local.ref, big.ref]);
      final state = memeStateFor(quiz, library)!;
      expect(state.serverSetIds, {'big'});
      expect(state.localSets, [local.ref]);
      expect(state.templates, hasLength(5));
    });

    testWidgets('is told when the server set cannot be loaded', (tester) async {
      final result = await openDialog(tester, quizOf([big.ref]));
      store.offline = true;
      await tester.tap(find.byKey(const ValueKey('meme-prepare-host')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('meme-prepare-server-error')),
        findsOneWidget,
      );
      expect(find.textContaining('Große Kiste'), findsWidgets);
      expect(result(), isNull);

      // The connection is back: the same button tries again.
      store.offline = false;
      await tester.tap(find.byKey(const ValueKey('meme-prepare-host')));
      await tester.pumpAndSettle();
      expect(result(), isNotNull);
    });

    testWidgets('without a server sees no server sets and no errors', (
      tester,
    ) async {
      store.offline = true;
      await openDialog(tester, quizOf([big.ref]));
      expect(find.byKey(const ValueKey('meme-pick-server-big')), findsNothing);
      // As before: the set is missing on this device.
      expect(find.byKey(const ValueKey('meme-prepare-import')), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('meme-prepare-host')),
            )
            .onPressed,
        isNull,
      );
      expect(
        find.byKey(const ValueKey('meme-prepare-server-error')),
        findsNothing,
      );
    });

    testWidgets('sees why its server offers no sets', (tester) async {
      store.offline = true;
      await openDialog(tester, quizOf(const []));
      expect(
        find.byKey(const ValueKey('meme-pick-server-problem')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('meme-prepare-unlock-hint')),
        findsNothing,
      );
    });

    testWidgets('in a browser is led to unlocking it', (tester) async {
      MemeServerAccess.inBrowser = true;
      addTearDown(() => MemeServerAccess.inBrowser = false);
      MemeServerAccess.use(MemeServerAccess(null));
      await openDialog(tester, quizOf(const []));
      expect(
        find.byKey(const ValueKey('meme-prepare-unlock-hint')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('meme-pick-server-problem')),
        findsNothing,
      );
    });

    testWidgets('is warned when devices cannot get the pictures', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final engine = QuizEngineBloc(meme: party(quizOf([big.ref])));
      addTearDown(engine.close);
      engine
        ..add(PlayerJoinedEvent(Player(id: 'p1', name: 'Anna')))
        ..add(const ReportMemeSetsEvent(playerId: 'p1', available: []));
      await tester.runAsync(pumpEventQueue);
      Future<void> show() => tester.pumpWidget(
        _app(
          Scaffold(
            body: SingleChildScrollView(
              child: MemeHostSettings(game: engine.state.game, engine: engine),
            ),
          ),
        ),
      );
      final hint = find.byKey(const ValueKey('meme-server-sets-hint'));
      await show();
      await tester.pumpAndSettle();
      expect(hint, findsOneWidget);
      engine.add(const SetMemeStreamingEvent(true));
      await tester.runAsync(pumpEventQueue);
      await show();
      await tester.pumpAndSettle();
      expect(hint, findsNothing);
    });

    testWidgets('finds server sets in the editor picker too', (tester) async {
      var chosen = const <MemeSetRef>[];
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => MemeSetPicker(
                selected: chosen,
                onChanged: (sets) => setState(() => chosen = sets),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('meme-pick-server-big')));
      await tester.pumpAndSettle();
      expect(chosen, [big.ref]);
      expect(store.requested, isEmpty);
      expect(store.loadedSets, isEmpty);
    });
  });

  group('a player', () {
    Future<(PreviewSession, String)> join(
      WidgetTester tester,
      Quiz quiz, {
      MemeLibrary hostLibrary = const MemeLibrary(),
    }) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final session = PreviewSession(quiz, meme: party(quiz, hostLibrary));
      addTearDown(session.close);
      final anna = session.addParticipant(name: 'Anna');
      session.addParticipant(name: 'Ben');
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
        _app(
          Scaffold(
            body: BlocProvider.value(
              value: player,
              child: const LocalPlayerBoard(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return (session, anna);
    }

    testWidgets('loads only the own template, by id', (tester) async {
      final (session, anna) = await join(tester, quizOf([big.ref]));
      // No import card: nobody misses a server set.
      expect(find.byType(MemePlayerView), findsOneWidget);
      expect(find.byKey(const ValueKey('meme-missing-sets')), findsNothing);
      // The lobby shows no template, so nothing was asked for yet.
      expect(store.requested, isEmpty);

      store.gate = Completer<void>();
      session.send(const StartGameEvent());
      session.send(const StartMemeRoundEvent());
      await tester.runAsync(session.flush);
      await tester.pumpAndSettle();
      final own = session.engine.state.game.meme!.assignments[anna]!;
      // While the picture is on its way: a still placeholder, the page
      // works (pumpAndSettle returned).
      expect(find.byKey(const ValueKey('meme-loading-template')), findsOne);
      expect(find.byKey(const ValueKey('meme-missing-template')), findsNothing);
      expect(store.requested, [own]);

      store.gate!.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('meme-loading-template')), findsNothing);
      final view = find.byKey(const ValueKey('meme-editor-preview'));
      expect(
        find.descendant(of: view, matching: find.byType(Image)),
        findsOneWidget,
      );
      // Only the own template travelled: not the other player's, not the
      // rest of the set.
      expect(store.requested, [own]);
      expect(find.byKey(const ValueKey('meme-submit')), findsOneWidget);
    });

    testWidgets('can retry a picture that failed', (tester) async {
      final (session, anna) = await join(tester, quizOf([big.ref]));
      store.offline = true;
      session.send(const StartGameEvent());
      session.send(const StartMemeRoundEvent());
      await tester.runAsync(session.flush);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('meme-failed-template')), findsOne);
      // The round goes on around the missing picture.
      expect(find.byKey(const ValueKey('meme-submit')), findsOneWidget);

      store.offline = false;
      await tester.tap(find.byKey(const ValueKey('meme-retry-template')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('meme-failed-template')), findsNothing);
      final own = session.engine.state.game.meme!.assignments[anna]!;
      expect(store.requested, [own, own]);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('meme-editor-preview')),
          matching: find.byType(Image),
        ),
        findsOneWidget,
      );
    });

    testWidgets('tries a failed picture again on its own', (tester) async {
      final (session, _) = await join(tester, quizOf([big.ref]));
      store.offline = true;
      session.send(const StartGameEvent());
      session.send(const StartMemeRoundEvent());
      await tester.runAsync(session.flush);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('meme-failed-template')), findsOne);
      store.offline = false;
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('meme-failed-template')), findsNothing);
      expect(store.requested, hasLength(2));
    });

    testWidgets('of a mixed party still needs the local set', (tester) async {
      var (library, set) = const MemeLibrary().createSet('classic');
      library = library.addToSet(set.id, [_picture(80)]);
      final local = library.sets[set.id]!.ref;
      // The host holds the local set, this player's device does not.
      final (session, anna) = await join(
        tester,
        quizOf([local, big.ref]),
        hostLibrary: library,
      );
      expect(find.byKey(const ValueKey('meme-missing-sets')), findsOneWidget);
      // The card names the local set only.
      expect(find.textContaining('classic'), findsOneWidget);
      expect(find.textContaining('Große Kiste'), findsNothing);
      await tester.runAsync(session.flush);
      expect(session.engine.state.game.meme!.missingSets[anna], [local.id]);
      expect(store.requested, isEmpty);
    });
  });

  group('the TV and the host', () {
    Future<PreviewSession> voting(Quiz quiz) async {
      final session = PreviewSession(quiz, meme: party(quiz));
      addTearDown(session.close);
      session
        ..addParticipant(name: 'Anna')
        ..addParticipant(name: 'Ben')
        ..send(const StartGameEvent())
        ..send(const StartMemeRoundEvent())
        ..send(const CloseMemeWritingEvent());
      await session.flush();
      return session;
    }

    testWidgets('the TV loads the meme on stage, not the next one', (
      tester,
    ) async {
      final session = (await tester.runAsync(() => voting(quizOf([big.ref]))))!;
      final meme = session.engine.state.game.meme!;
      expect(meme.phase, MemePhase.voting);
      await tester.pumpWidget(
        _app(Scaffold(body: TvCanvas(game: session.guestGame))),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('tv-meme-stage')), findsOneWidget);
      expect(find.byKey(const ValueKey('meme-missing-template')), findsNothing);
      expect(find.byKey(const ValueKey('meme-loading-template')), findsNothing);
      expect(
        find.descendant(
          of: find.byType(MemeView),
          matching: find.byType(Image),
        ),
        findsOneWidget,
      );
      expect(store.requested, [meme.currentEntry!.imageId]);
    });

    testWidgets('the host panel shows the meme on stage from the server', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final quiz = quizOf([big.ref]);
      final session = (await tester.runAsync(() => voting(quiz)))!;
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Builder(
              builder: (context) => ListView(
                children: [
                  buildGameSections(
                    context,
                    engine: session.engine,
                    engineState: session.engine.state,
                    quizName: quiz.name,
                  )[DashboardSection.liveRound]!,
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(MemeHostPanel), findsOneWidget);
      expect(find.byKey(const ValueKey('meme-missing-template')), findsNothing);
      expect(store.requested, [
        session.engine.state.game.meme!.currentEntry!.imageId,
      ]);
    });

    testWidgets('a party of local sets never asks the server', (tester) async {
      var (library, set) = const MemeLibrary().createSet('classic');
      library = library.addToSet(set.id, [_picture(80), _picture(81)]);
      final quiz = quizOf([library.sets[set.id]!.ref]);
      // The TV device does not hold the set (its library is empty).
      final session = (await tester.runAsync(() async {
        final session = PreviewSession(quiz, meme: memeStateFor(quiz, library));
        addTearDown(session.close);
        session
          ..addParticipant(name: 'Anna')
          ..addParticipant(name: 'Ben')
          ..send(const StartGameEvent())
          ..send(const StartMemeRoundEvent())
          ..send(const CloseMemeWritingEvent());
        await session.flush();
        return session;
      }))!;
      expect(session.engine.state.game.meme!.usesServerSets, isFalse);
      await tester.pumpWidget(
        _app(Scaffold(body: TvCanvas(game: session.guestGame))),
      );
      await tester.pumpAndSettle();
      // As before: missing on this device, and no request.
      expect(find.byKey(const ValueKey('meme-missing-template')), findsOne);
      expect(store.requested, isEmpty);
    });

    testWidgets('the template review builds only what is on screen', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(700, 500);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      // A set far larger than the screen.
      remote = [for (var i = 0; i < 60; i++) _picture(100 + i)];
      big = MemeServerSet(
        id: 'big',
        versionId: 'v8',
        name: 'Große Kiste',
        images: [for (final image in remote) image.withoutData()],
      );
      store = _FakeStore([big], remote);
      MemeServerAccess.use(MemeServerAccess(store));
      final quiz = quizOf([big.ref]);
      final session = PreviewSession(quiz, meme: party(quiz));
      addTearDown(session.close);
      await tester.runAsync(session.flush);
      await tester.pumpWidget(
        _app(MemeTemplateReviewPage(engine: session.engine)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(MemeBoxesPreview), findsWidgets);
      expect(store.requested.length, lessThan(30));
      expect(store.requested.toSet().length, store.requested.length);
    });
  });
}
