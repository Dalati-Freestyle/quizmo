/// A browser shows the pictures of its own meme library without reading all
/// of them into memory (#216).
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:quizmo/core/data/meme_library_repository.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/memes/meme_library_access.dart';
import 'package:quizmo/presentation/memes/meme_view.dart';

MemeImage _template(int width) => MemeImage(
  asset: MediaAsset.upload(
    Uint8List.fromList(img.encodePng(img.Image(width: width, height: 60))),
    'png',
  ),
  name: 'meme$width',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ensureMemeFonts);

  late MemeLibraryRepository repository;
  late MemeLibraryAccess access;
  late List<String> ids;

  setUp(() async {
    repository = MemeLibraryRepository.memory();
    final (empty, set) = const MemeLibrary().createSet('Katzen');
    final library = empty.addToSet(set.id, [_template(80), _template(81)]);
    ids = library.images.keys.toList();
    await repository.save(library);
    access = MemeLibraryAccess(repository, byId: true);
    MemeLibraryAccess.use(access);
  });

  testWidgets('a meme loads only its own picture', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              child: MemeView(imageId: ids.first, boxes: const []),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('meme-missing-template')), findsNothing);
    expect(find.byType(Image), findsOneWidget);
    // The library itself was never read, only its index.
    expect(access.library.value, isNull);
    expect(
      access.party.value!.images.values.any((i) => i.asset.hasData),
      false,
    );
    expect(access.pictures!.cachedPicture(ids.first), isNotNull);
    expect(access.pictures!.cachedPicture(ids.last), isNull);
    expect(access.has(ids.last), isTrue);
    expect(access.has('0' * 64), isFalse);
  });

  test('an import lets go of its pictures, the sets stay known', () async {
    await access.loadForParty();
    final library = await access.update((library) {
      final (next, set) = library.createSet('Hunde');
      return next.addToSet(set.id, [_template(90)]);
    });
    expect(access.party.value, library);
    expect(library.images.values.every((i) => i.asset.hasData), isTrue);
    await access.release();
    expect(access.library.value, isNull);
    expect(access.party.value!.sets.keys, library.sets.keys);
    expect(
      access.party.value!.images.values.any((i) => i.asset.hasData),
      isFalse,
    );
    // The editor reads everything again when it opens.
    expect((await access.load()).images.values.first.asset.hasData, isTrue);
  });

  test('apps keep reading from the storage when somebody looks', () async {
    final app = MemeLibraryAccess(repository, byId: false);
    final library = await app.loadForParty();
    expect(identical(app.party.value, library), isTrue);
    expect(app.pictures, isNull);
    await app.release();
    expect(app.library.value, isNotNull);
  });
}
