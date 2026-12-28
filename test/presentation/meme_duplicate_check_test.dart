/// The page "Duplikate suchen" with real background isolates (#159).
library;

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/core/data/background.dart';
import 'package:quizmo/core/data/meme_library_repository.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/memes/meme_library_access.dart';
import 'package:quizmo/presentation/memes/meme_library_ui.dart';

MemeImage _gradient(int size, {required bool rising}) {
  final image = img.Image(width: size, height: size);
  for (final pixel in image) {
    final value = pixel.x * 255 ~/ size;
    final shown = rising ? value : 255 - value;
    pixel.setRgb(shown, shown, shown);
  }
  return MemeImage(
    asset: MediaAsset.upload(Uint8List.fromList(img.encodePng(image)), 'png'),
    name: '${rising ? 'hell' : 'dunkel'}$size',
  );
}

void main() {
  testWidgets('finds and merges duplicates in a real isolate', (tester) async {
    runBackgroundWorkInline = false;
    addTearDown(() => runBackgroundWorkInline = true);
    final access = MemeLibraryAccess(MemeLibraryRepository.memory());
    MemeLibraryAccess.use(access);
    final small = _gradient(90, rising: true);
    final large = _gradient(180, rising: true);
    final other = _gradient(90, rising: false);

    Future<void> settle(bool Function() done) => tester.runAsync(() async {
      for (var i = 0; i < 400 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        await tester.pump();
      }
    });

    late String setId;
    await tester.runAsync(
      () => access.update((library) {
        final (next, set) = library.createSet('Set');
        setId = set.id;
        return next.addToSet(set.id, [small, large, other]);
      }),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: MemeDuplicateCheckPage(
          quizzes: const [],
          saveQuizzes: (_) async {},
        ),
      ),
    );
    final all = find.byKey(const ValueKey('meme-duplicates-all'));
    await settle(() => all.evaluate().isNotEmpty);
    expect(tester.takeException(), isNull);
    expect(all, findsOneWidget);
    await tester.tap(all);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('meme-duplicates-apply')));
    final none = find.text('Keine ähnlichen Bilder gefunden.');
    await settle(() => none.evaluate().isNotEmpty);
    // The merged picture does not come up again.
    expect(none, findsOneWidget);
    expect(access.library.value!.sets[setId]!.imageIds, [large.id, other.id]);
  });
}
