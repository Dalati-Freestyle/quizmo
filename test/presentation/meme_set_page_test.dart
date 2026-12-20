/// Large meme sets on a phone: the set page builds only the rows on screen,
/// and stills are decoded as small as they are drawn, a GIF as its first
/// frame (an Android phone ran out of memory scrolling a set of thousands).
library;

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/core/data/meme_library_repository.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/memes/meme_library_access.dart';
import 'package:quizmo/presentation/memes/meme_library_ui.dart';
import 'package:quizmo/presentation/memes/meme_view.dart';

MemeImage _template(int index) => MemeImage(
  asset: MediaAsset.upload(
    Uint8List.fromList(
      img.encodePng(
        img.Image(width: 20 + index % 50, height: 10 + index ~/ 50),
      ),
    ),
    'png',
  ),
  name: 'meme$index',
);

/// Resolves [provider] outside the fake clock of the test, where real
/// decoding runs.
Future<ui.Image> _resolve(WidgetTester tester, ImageProvider provider) async {
  final info = await tester.runAsync(() {
    final done = Completer<ImageInfo>();
    late final ImageStreamListener listener;
    final stream = provider.resolve(ImageConfiguration.empty);
    listener = ImageStreamListener((info, _) {
      stream.removeListener(listener);
      done.complete(info);
    }, onError: done.completeError);
    stream.addListener(listener);
    return done.future;
  });
  return info!.image;
}

void main() {
  testWidgets('a set of hundreds builds only the rows on screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final access = MemeLibraryAccess(MemeLibraryRepository.memory());
    MemeLibraryAccess.use(access);
    final templates = [for (var i = 0; i < 400; i++) _template(i)];
    late String setId;
    await tester.runAsync(
      () => access.update((library) {
        final (lib, set) = library.createSet('Riesig');
        setId = set.id;
        return lib.addToSet(set.id, templates);
      }),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: MemeSetPage(
          setId: setId,
          quizzes: const [],
          saveQuizzes: (_) async {},
        ),
      ),
    );
    await tester.pump();
    final tiles = find.byWidgetPredicate(
      (widget) =>
          widget.key is ValueKey<String> &&
          (widget.key! as ValueKey<String>).value.startsWith(
            'meme-template-tile-',
          ),
    );
    expect(find.text('400 Vorlagen'), findsOneWidget);
    final built = tester.widgetList(tiles).length;
    expect(built, greaterThan(0));
    expect(built, lessThan(40));
    // Scrolling far down builds the tiles there instead.
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -20000));
    await tester.pump();
    expect(
      find.byKey(ValueKey('meme-template-tile-${templates.first.id}')),
      findsNothing,
    );
    expect(tester.widgetList(tiles).length, lessThan(40));
  });

  testWidgets('a still is decoded at its drawn size, a GIF as one frame', (
    tester,
  ) async {
    final big = Uint8List.fromList(
      img.encodePng(img.Image(width: 1600, height: 800)),
    );
    final small = await _resolve(
      tester,
      MemeStillImage(big, id: 'big', width: 200, height: 100),
    );
    expect(small.width, 200);
    expect(small.height, 100);
    // Never larger than the picture.
    final full = await _resolve(
      tester,
      MemeStillImage(big, id: 'big', width: 4000),
    );
    expect(full.width, 1600);

    final animation = img.Image(width: 40, height: 20, numChannels: 4)
      ..clear(img.ColorRgb8(255, 0, 0));
    animation.addFrame(
      img.Image(width: 40, height: 20, numChannels: 4)
        ..clear(img.ColorRgb8(0, 0, 255)),
    );
    final gif = Uint8List.fromList(img.encodeGif(animation));
    final completer = MemeStillImage(gif, id: 'gif').loadImage(
      MemeStillImage(gif, id: 'gif'),
      (buffer, {getTargetSize}) => ui.instantiateImageCodecWithSize(
        buffer,
        getTargetSize: getTargetSize,
      ),
    );
    expect(completer, isA<OneFrameImageStreamCompleter>());
  });

  test('the search matches every word, ignoring case, accents and marks', () {
    expect(memeNameMatches('Ariel singt', 'ariel'), isTrue);
    expect(memeNameMatches('ariel-unter-wasser', 'Ariel Wasser'), isTrue);
    expect(memeNameMatches('Ariel', 'ariel wasser'), isFalse);
    expect(memeNameMatches('Müller Café', 'muller cafe'), isTrue);
    expect(memeNameMatches('Drake', ''), isTrue);
    expect(memeNameMatches('Drake', 'ariel'), isFalse);
  });

  testWidgets('searching a set shows only the templates that match', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final access = MemeLibraryAccess(MemeLibraryRepository.memory());
    MemeLibraryAccess.use(access);
    final ariel = _template(1).copyWith(name: 'Ariel unter Wasser');
    final arielToo = _template(2).copyWith(name: 'ariel-singt');
    final drake = _template(3).copyWith(name: 'Drake');
    late String setId;
    await tester.runAsync(
      () => access.update((library) {
        final (lib, set) = library.createSet('Disney');
        setId = set.id;
        return lib.addToSet(set.id, [ariel, arielToo, drake]);
      }),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: MemeSetPage(
          setId: setId,
          quizzes: const [],
          saveQuizzes: (_) async {},
        ),
      ),
    );
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('meme-set-search')),
      'Ariel',
    );
    await tester.pump();
    expect(find.text('2 von 3 Vorlagen'), findsOneWidget);
    expect(
      find.byKey(ValueKey('meme-template-tile-${ariel.id}')),
      findsOneWidget,
    );
    expect(
      find.byKey(ValueKey('meme-template-tile-${arielToo.id}')),
      findsOneWidget,
    );
    expect(
      find.byKey(ValueKey('meme-template-tile-${drake.id}')),
      findsNothing,
    );
    await tester.enterText(
      find.byKey(const ValueKey('meme-set-search')),
      'Nemo',
    );
    await tester.pump();
    expect(find.text('Keine Vorlage passt zu „Nemo“.'), findsOneWidget);
    await tester.tap(find.byTooltip('Suche löschen'));
    await tester.pump();
    expect(find.text('3 Vorlagen'), findsOneWidget);
  });

  testWidgets('a GIF is marked and plays only while it is held down', (
    tester,
  ) async {
    final animation = img.Image(width: 40, height: 20, numChannels: 4)
      ..clear(img.ColorRgb8(255, 0, 0));
    animation.addFrame(
      img.Image(width: 40, height: 20, numChannels: 4)
        ..clear(img.ColorRgb8(0, 0, 255)),
    );
    final gif = MemeImage(
      asset: MediaAsset.upload(
        Uint8List.fromList(img.encodeGif(animation)),
        'gif',
      ),
      name: 'Tanzen',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(width: 160, height: 80, child: MemeStill(image: gif)),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('meme-gif-badge')), findsOneWidget);
    expect(find.byKey(const ValueKey('meme-still')), findsOneWidget);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(MemeStill)),
    );
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    expect(find.byKey(const ValueKey('meme-gif-playing')), findsOneWidget);
    await gesture.up();
    await tester.pump();
    expect(find.byKey(const ValueKey('meme-still')), findsOneWidget);
    // A picture that is no GIF carries no mark.
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 160,
          height: 80,
          child: MemeStill(image: _template(5)),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('meme-gif-badge')), findsNothing);
  });
}
