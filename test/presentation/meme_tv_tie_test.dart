/// Memes that share the first place stand on the TV in the same size.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quizmo/core/data/meme_library_repository.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:quizmo/presentation/memes/meme_library_access.dart';
import 'package:quizmo/presentation/memes/meme_tv_stage.dart';
import 'package:quizmo/presentation/memes/meme_view.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ensureMemeFonts);

  Future<void> show(WidgetTester tester, List<int> points) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    MemeLibraryAccess.use(MemeLibraryAccess(MemeLibraryRepository.memory()));
    final game = GameState(
      meme: MemeState(
        sets: const [MemeSetRef(id: 's', versionId: 'v', name: 'Set')],
        templates: const {},
        phase: MemePhase.roundResult,
        round: 1,
        results: [
          for (final (index, value) in points.indexed)
            MemeResult(
              authorId: 'author $index',
              entry: const MemeEntry(imageId: 'x'),
              points: value,
            ),
        ],
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        home: Scaffold(body: TvMemeStage(game: game)),
      ),
    );
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 5));
    expect(tester.takeException(), isNull);
  }

  Finder winner(int index) =>
      find.byKey(ValueKey('tv-meme-winner-author $index'));

  for (final count in [2, 3, 4, 5, 8]) {
    testWidgets('$count memes on the first place are equally large', (
      tester,
    ) async {
      await show(tester, [for (var i = 0; i < count; i++) 700, 300]);
      final size = tester.getSize(winner(0));
      for (var i = 0; i < count; i++) {
        expect(tester.getSize(winner(i)), size);
        expect(find.text('1. author $i'), findsOneWidget);
      }
      // Two leave room for the next place, which stays smaller.
      expect(
        find.text('3. author 2'),
        count == 2 ? findsOneWidget : findsNothing,
      );
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('more ties than fit are counted', (tester) async {
    await show(tester, List.filled(12, 500));
    expect(winner(7), findsOneWidget);
    expect(winner(8), findsNothing);
    expect(find.textContaining('…'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a single best meme stays the largest', (tester) async {
    await show(tester, [900, 500, 500]);
    expect(find.text('1. author 0'), findsOneWidget);
    expect(find.text('2. author 1'), findsOneWidget);
    expect(find.text('2. author 2'), findsOneWidget);
    expect(winner(0), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
