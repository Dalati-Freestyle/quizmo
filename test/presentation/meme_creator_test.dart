/// "Meme erstellen" (#206): choose a template, caption it, get a picture; an
/// own picture may join the meme library with its boxes, without the texts.
library;

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/core/crypto/media_vault.dart';
import 'package:quizmo/core/data/meme_library_repository.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/meme_server_store.dart';
import 'package:quizmo/presentation/common/role_selection_page.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:quizmo/presentation/memes/meme_creator_page.dart';
import 'package:quizmo/presentation/memes/meme_library_access.dart';
import 'package:quizmo/presentation/memes/meme_server_access.dart';
import 'package:quizmo/presentation/memes/meme_video_encoder.dart';
import 'package:quizmo/presentation/memes/meme_view.dart';
import 'package:quizmo/presentation/quizmaster/editor/quiz_library_cubit.dart';
import 'package:quizmo/core/data/quiz_repository.dart';

import '../helpers/fake_meme_video_encoder.dart';

MemeImage _picture(
  int width,
  String name, {
  List<MemeTextBox> boxes = const [],
}) => MemeImage(
  asset: MediaAsset.upload(
    Uint8List.fromList(
      img.encodePng(
        img.Image(width: width, height: 200)..clear(img.ColorRgb8(30, 90, 30)),
      ),
    ),
    'png',
  ),
  name: name,
  boxes: boxes,
);

/// A server with one set; records which pictures it is asked for.
class _Store implements MemeServerStore {
  _Store(this.set, Iterable<MemeImage> pictures)
    : _pictures = {for (final image in pictures) image.id: image.asset.bytes!};

  final MemeServerSet set;
  final Map<String, Uint8List> _pictures;
  final requested = <String>{};

  @override
  Future<List<MemeServerSetInfo>> catalog() async => [
    MemeServerSetInfo(
      id: set.id,
      versionId: set.versionId,
      name: set.name,
      count: set.images.length,
    ),
  ];

  @override
  Future<MemeServerSet> loadSet(String setId) async => set;

  @override
  Future<BlockGrant?> grantOf(MediaAsset asset, Uri server) async => null;

  @override
  Uint8List? cachedAsset(String assetId) =>
      requested.contains(assetId) ? _pictures[assetId] : null;

  @override
  Future<Uint8List> asset(String assetId) async {
    requested.add(assetId);
    return _pictures[assetId]!;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Loaded once for real: a future of one test's fake time never completes in
  // the next one.
  setUpAll(ensureMemeFonts);

  final drake = _picture(
    300,
    'drake-nein',
    boxes: const [
      MemeTextBox(
        left: 0.5,
        top: 0,
        right: 1,
        bottom: 0.5,
        hint: 'Was Drake ablehnt',
      ),
    ],
  );
  final katze = _picture(310, 'katze');
  final saved = <(String, Uint8List, String)>[];
  late MemeLibraryAccess library;

  MemeLibrary filled() {
    final (first, animals) = const MemeLibrary().createSet('Tiere');
    final (second, classics) = first.createSet('Klassiker');
    return second.addToSet(animals.id, [katze]).addToSet(classics.id, [drake]);
  }

  Future<void> open(
    WidgetTester tester, {
    MemeLibrary start = const MemeLibrary(),
    MemeImage? own,
    Size size = const Size(1200, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    saved.clear();
    library = MemeLibraryAccess(MemeLibraryRepository.memory());
    MemeLibraryAccess.use(library);
    await library.update((_) => start);
    final quizzes = QuizLibraryCubit(repository: InMemoryQuizRepository());
    addTearDown(quizzes.close);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        locale: const Locale('en'),
        home: MemeCreatorPage(
          quizLibrary: quizzes,
          pick: () async => own == null
              ? null
              : (name: '${own.name}.png', bytes: own.asset.bytes!),
          save: (name, bytes, mimeType) async {
            saved.add((name, bytes, mimeType));
            return true;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder key(String value) => find.byKey(ValueKey(value));

  /// Taps something that renders or decodes for real.
  Future<void> tapAndWork(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
  }

  testWidgets('the main menu leads to the creator', (tester) async {
    MemeLibraryAccess.use(MemeLibraryAccess(MemeLibraryRepository.memory()));
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(
        localizationsDelegates: [AppLocalizations.delegate],
        home: RoleSelectionPage(),
      ),
    );
    await tester.pumpAndSettle();
    await tapAndWork(tester, key('open-meme-creator'));
    expect(find.byType(MemeCreatorPage), findsOneWidget);
    // Nothing here yet: both ways in are offered.
    expect(key('meme-creator-import'), findsOneWidget);
    expect(key('meme-creator-own'), findsOneWidget);
    await tester.pump(const Duration(minutes: 1));
  });

  testWidgets('search and set narrow the templates', (tester) async {
    await open(tester, start: filled());
    final drakeTile = key('meme-creator-tile-${drake.id}');
    final catTile = key('meme-creator-tile-${katze.id}');
    expect(drakeTile, findsOneWidget);
    expect(catTile, findsOneWidget);

    await tester.enterText(key('meme-creator-search'), 'DRAKE');
    await tester.pumpAndSettle();
    expect(drakeTile, findsOneWidget);
    expect(catTile, findsNothing);
    await tester.enterText(key('meme-creator-search'), '');
    await tester.pumpAndSettle();

    await tester.tap(find.text('All sets'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tiere').last);
    await tester.pumpAndSettle();
    expect(drakeTile, findsNothing);
    expect(catTile, findsOneWidget);
  });

  testWidgets('a moving meme is a video, or a GIF when chosen', (tester) async {
    final device = memeVideoEncoder;
    addTearDown(() => memeVideoEncoder = device);
    final encoder = memeVideoEncoder = FakeMemeVideoEncoder();
    final frames = img.Image(width: 120, height: 80)
      ..clear(img.ColorRgb8(200, 0, 0))
      ..frameDuration = 100;
    frames.addFrame(
      img.Image(width: 120, height: 80)
        ..clear(img.ColorRgb8(0, 0, 200))
        ..frameDuration = 100,
    );
    final gif = MemeImage(
      asset: MediaAsset.upload(img.encodeGif(frames), 'gif'),
      name: 'tanz',
    );
    final (empty, set) = const MemeLibrary().createSet('GIFs');
    final start = empty.addToSet(set.id, [gif]);
    await open(tester, start: start, size: const Size(390, 844));
    await tester.tap(key('meme-creator-tile-${gif.id}'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    final choice = key('meme-creator-motion');
    expect(choice, findsOneWidget);
    expect(tester.takeException(), isNull);

    await tapAndWork(tester, key('meme-creator-save'));
    expect(saved.single.$1, endsWith('.mp4'));
    expect(saved.single.$3, 'video/mp4');

    await tester.ensureVisible(choice);
    await tester.tap(find.descendant(of: choice, matching: find.text('GIF')));
    await tester.pump();
    await tapAndWork(tester, key('meme-creator-save'));
    expect(saved.last.$1, endsWith('.gif'));
    expect(saved.last.$3, 'image/gif');
    expect(encoder.writers, hasLength(1));

    // No encoder: no choice, but the reason.
    memeVideoEncoder = FakeMemeVideoEncoder(available: false);
    await tester.pumpWidget(const SizedBox());
    await open(tester, start: start);
    await tester.tap(key('meme-creator-tile-${gif.id}'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(choice, findsNothing);
    expect(find.textContaining('No video can be created here'), findsOneWidget);
    await tapAndWork(tester, key('meme-creator-save'));
    expect(saved.single.$1, endsWith('.gif'));
    expect(find.textContaining('Saved as a GIF.'), findsOneWidget);
  });

  testWidgets('a captioned template becomes a picture file', (tester) async {
    await open(tester, start: filled());
    await tester.tap(key('meme-creator-tile-${drake.id}'));
    await tester.pumpAndSettle();
    expect(find.text('Was Drake ablehnt'), findsWidgets);

    await tapAndWork(tester, key('meme-creator-save'));
    await tester.enterText(key('meme-creator-text-0'), 'PARTY');
    await tester.pumpAndSettle();
    await tapAndWork(tester, key('meme-creator-save'));

    expect(saved, hasLength(2));
    final (name, bytes, mimeType) = saved.last;
    expect(name, startsWith('drake-nein_'));
    expect(name, endsWith('.png'));
    expect(mimeType, 'image/png');
    final picture = img.decodePng(bytes)!;
    expect((picture.width, picture.height), (300, 200));
    // The text is in the file.
    expect(bytes, isNot(saved.first.$2));
    // A template of the library is not offered to the library.
    expect(key('meme-keep-yes'), findsNothing);
    expect(key('meme-creator-keep'), findsNothing);
  });

  testWidgets('a cropped picture is saved as cropped (#214)', (tester) async {
    await open(tester, start: filled());
    await tester.tap(key('meme-creator-tile-${katze.id}'));
    await tester.pumpAndSettle();
    await tester.tap(key('meme-crop'));
    await tester.pumpAndSettle();
    // Not savable before the frame is taken.
    expect(
      tester.widget<FilledButton>(key('meme-creator-save')).onPressed,
      isNull,
    );
    final picture = tester.getRect(key('meme-crop-picture'));
    final drag = await tester.startGesture(
      tester.getCenter(key('meme-crop-bottom-right')),
    );
    await drag.moveBy(Offset(-picture.width / 2, 0));
    await drag.up();
    await tester.pumpAndSettle();
    await tester.tap(key('meme-crop-done'));
    await tester.pumpAndSettle();
    await tapAndWork(tester, key('meme-creator-save'));
    final file = img.decodePng(saved.single.$2)!;
    expect(file.height, 200);
    expect(file.width, closeTo(155, 6));
  });

  testWidgets('unsaved texts are not thrown away by accident', (tester) async {
    await open(tester, start: filled());
    await tester.tap(key('meme-creator-tile-${drake.id}'));
    await tester.pumpAndSettle();
    await tester.enterText(key('meme-creator-text-0'), 'PARTY');
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(find.text('PARTY'), findsWidgets);

    // Saved: leaving asks nothing any more.
    await tapAndWork(tester, key('meme-creator-save'));
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(key('meme-creator-tile-${drake.id}'), findsOneWidget);
  });

  testWidgets(
    'an own picture joins the library with its boxes, without the texts',
    (tester) async {
      final dog = _picture(320, 'hund');
      await open(tester, start: filled(), own: dog);
      await tapAndWork(tester, key('meme-creator-own'));
      // Top and bottom are there from the start; one goes, one is new.
      await tester.tap(key('meme-creator-remove-1'));
      await tester.pumpAndSettle();
      await tester.tap(key('meme-creator-add'));
      await tester.pumpAndSettle();
      await tester.enterText(key('meme-creator-text-0'), 'GEHEIM');
      await tester.pumpAndSettle();
      await tapAndWork(tester, key('meme-creator-save'));
      expect(saved, hasLength(1));

      // Asked once the meme is done.
      expect(key('meme-keep-yes'), findsOneWidget);
      await tester.tap(key('meme-keep-set'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create a new set').last);
      await tester.pumpAndSettle();
      await tester.enterText(key('meme-keep-new-set'), 'Meine');
      await tester.pumpAndSettle();
      await tapAndWork(tester, key('meme-keep-yes'));

      final next = library.library.value!;
      final set = next.sets.values.singleWhere((set) => set.name == 'Meine');
      final template = next.imagesOf(set).single;
      expect(template.id, dog.id);
      expect(template.name, 'hund');
      expect(template.boxes, hasLength(2));
      expect(template.boxes.first, MemeTextBox.classic.first);
      expect(
        template.boxes.every(
          (box) => box.hint.isEmpty && box.defaultText.isEmpty,
        ),
        isTrue,
      );
      expect(key('meme-creator-keep'), findsNothing);
    },
  );

  testWidgets('a declined own picture stays out and is asked for only once', (
    tester,
  ) async {
    await open(tester, own: _picture(330, 'hund'));
    await tapAndWork(tester, key('meme-creator-own'));
    await tapAndWork(tester, key('meme-creator-save'));
    await tester.tap(key('meme-keep-no'));
    await tester.pumpAndSettle();
    await tapAndWork(tester, key('meme-creator-save'));
    expect(key('meme-keep-yes'), findsNothing);
    expect(library.library.value!.images, isEmpty);
    // Still possible by hand.
    expect(key('meme-creator-keep'), findsOneWidget);
  });

  testWidgets('on a phone the picture stays still and nothing overflows', (
    tester,
  ) async {
    await open(tester, start: filled(), size: const Size(360, 640));
    await tester.tap(key('meme-creator-tile-${drake.id}'));
    await tester.pumpAndSettle();
    await tester.tap(key('meme-creator-style-0'));
    await tester.pumpAndSettle();
    final box = key('meme-extra-box-0');
    final before = tester.getRect(box);
    final finger = await tester.startGesture(tester.getCenter(box));
    for (var step = 0; step < 10; step++) {
      await finger.moveBy(const Offset(0, 3));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await finger.up();
    await tester.pumpAndSettle();
    expect(tester.getRect(box).top, closeTo(before.top + 30, 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('sets of the server are offered, pictures one by one', (
    tester,
  ) async {
    final remote = [for (var i = 0; i < 60; i++) _picture(100 + i, 'r$i')];
    final store = _Store(
      MemeServerSet(
        id: 'big',
        versionId: 'v1',
        name: 'Große Kiste',
        images: [for (final image in remote) image.withoutData()],
      ),
      remote,
    );
    MemeServerAccess.use(MemeServerAccess(store));
    addTearDown(() => MemeServerAccess.use(MemeServerAccess(null)));
    await open(tester);
    expect(find.text('60 templates'), findsOneWidget);
    // Only what is on screen (and just below) is loaded.
    expect(store.requested, isNotEmpty);
    expect(store.requested.length, lessThan(40));

    await tester.tap(key('meme-creator-tile-${remote.first.id}'));
    await tester.pumpAndSettle();
    await tapAndWork(tester, key('meme-creator-save'));
    expect(saved.single.$1, startsWith('r0_'));
  });
}
