/// Download links (#161): the host's fields and the player's rows.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/memes/meme_download_links.dart';

const _set = MemeSetRef(id: 'set', versionId: 'v1', name: 'classic');
const _other = MemeSetRef(id: 'other', versionId: 'v1', name: 'cats');

void main() {
  testWidgets('the host enters, corrects and removes a link', (tester) async {
    final engine = QuizEngineBloc(
      meme: MemeState.start(const MemeFormat(sets: [_set]), const []),
    );
    addTearDown(engine.close);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BlocBuilder<QuizEngineBloc, QuizEngineState>(
            bloc: engine,
            builder: (context, state) =>
                MemeDownloadLinkFields(meme: state.game.meme!, engine: engine),
          ),
        ),
      ),
    );
    final field = find.byKey(const ValueKey('meme-link-all'));
    Future<void> enter(String text) async {
      await tester.enterText(field, text);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }

    await enter('nur text');
    expect(find.textContaining('http:// oder https://'), findsOneWidget);
    expect(engine.state.game.meme!.downloadLinks, isEmpty);
    await enter('https://example.org/a.zip');
    expect(find.textContaining('http:// oder https://'), findsNothing);
    expect(engine.state.game.meme!.downloadLinks, hasLength(1));
    await tester.tap(find.byTooltip('Link entfernen'));
    await tester.pumpAndSettle();
    expect(engine.state.game.meme!.downloadLinks, isEmpty);
  });

  testWidgets('a player sees the link for all and for missing sets only', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(340, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final meme =
        MemeState.start(
          const MemeFormat(sets: [_set, _other]),
          const [],
        ).copyWith(
          downloadLinks: const {
            MemeState.allSetsLink: 'https://example.org/all.zip',
            'set': 'https://example.org/classic.zip',
            'other': 'https://example.org/cats.zip',
          },
        );
    final links = memeLinksFor(meme, const [_set]);
    expect(links.map((link) => link.setName), [null, 'classic']);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              for (final (:setName, :uri) in links)
                MemeDownloadLinkRow(uri: uri, setName: setName),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Alle Sets der Party'), findsOneWidget);
    // The full address is confirmed before anything opens.
    await tester.tap(find.byKey(const ValueKey('meme-download-classic')));
    await tester.pumpAndSettle();
    expect(find.text('Link öffnen?'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('https://example.org/classic.zip'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('meme-download-qr-')));
    await tester.pumpAndSettle();
    expect(find.text('Auf einem anderen Gerät laden'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
