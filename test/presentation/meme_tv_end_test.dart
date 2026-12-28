/// The end of a Meme-Party on the TV shows the best meme of every round.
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

  testWidgets('five rounds: the TV turns to the later ones', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    MemeLibraryAccess.use(MemeLibraryAccess(MemeLibraryRepository.memory()));
    final game = GameState(
      meme: MemeState(
        sets: const [MemeSetRef(id: 's', versionId: 'v', name: 'Set')],
        templates: const {},
        phase: MemePhase.finished,
        round: 5,
        history: [
          for (var i = 1; i <= 5; i++)
            [
              MemeResult(
                authorId: 'author $i',
                entry: const MemeEntry(imageId: 'x'),
              ),
            ],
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
    expect(find.text('author 1'), findsOneWidget);
    expect(find.text('author 4'), findsNothing);
    await tester.pump(const Duration(seconds: 8));
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('author 1'), findsNothing);
    expect(find.text('author 4'), findsOneWidget);
    expect(find.text('author 5'), findsOneWidget);
    await tester.pump(const Duration(seconds: 12));
    expect(find.text('author 1'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
