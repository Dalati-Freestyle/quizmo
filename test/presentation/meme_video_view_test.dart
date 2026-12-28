/// Video meme templates (schema 28) in the views: lists show a still, a
/// meme shows the poster until the loop runs, the text boxes sit on top.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:quizmo/presentation/memes/meme_view.dart';

void main() {
  // Loaded once for real: a font that arrives during a test asks for another
  // frame after its end.
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ensureMemeFonts);

  final poster = MediaAsset.upload(
    Uint8List.fromList(img.encodePng(img.Image(width: 32, height: 16))),
    'png',
  );
  final video = MemeImage(
    asset: MediaAsset.upload(
      File('test/fixtures/meme_loop.mp4').readAsBytesSync(),
      'mp4',
    ),
    name: 'loop',
    boxes: const [MemeTextBox(left: 0.1, top: 0.1, right: 0.9, bottom: 0.4)],
    poster: poster,
  );

  Widget app(Widget child) => MaterialApp(
    localizationsDelegates: const [AppLocalizations.delegate],
    home: Scaffold(
      body: Center(child: SizedBox(width: 320, child: child)),
    ),
  );

  testWidgets('a list shows the poster with a video mark, never a player', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(SizedBox(height: 80, child: MemeStill(image: video))),
    );
    expect(find.byType(Image), findsOneWidget);
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
  });

  testWidgets('a video without poster shows a placeholder in lists', (
    tester,
  ) async {
    final bare = MemeImage(asset: video.asset, name: 'loop');
    await tester.pumpWidget(
      app(SizedBox(height: 80, child: MemeStill(image: bare))),
    );
    expect(
      find.byKey(const ValueKey('meme-video-placeholder')),
      findsOneWidget,
    );
  });

  testWidgets('a meme on a video keeps its format, poster and texts', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(
        MemeView(
          imageId: video.id,
          boxes: video.boxes,
          texts: const ['Hallo'],
          template: video,
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Hallo'), findsWidgets); // outline and fill
    expect(find.byType(Image), findsOneWidget); // the poster
    expect(tester.getSize(find.byType(AspectRatio).first).aspectRatio, 2.0);
  });
}
