/// The dialog that merges meme sets (#198).
library;

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/core/data/meme_library_repository.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/memes/meme_library_access.dart';
import 'package:quizmo/presentation/memes/meme_merge_dialog.dart';

MemeImage _template(int width) => MemeImage(
  asset: MediaAsset.upload(
    Uint8List.fromList(img.encodePng(img.Image(width: width, height: 10))),
    'png',
  ),
  name: 'meme$width',
);

void main() {
  testWidgets('choose, name and merge; the quiz follows', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final access = MemeLibraryAccess(MemeLibraryRepository.memory());
    MemeLibraryAccess.use(access);
    late MemeSet cats, dogs;
    await tester.runAsync(
      () => access.update((library) {
        final (one, first) = library.createSet('Katzen');
        final (two, second) = one
            .addToSet(first.id, [_template(20), _template(21)])
            .createSet('Hunde');
        final result = two.addToSet(second.id, [_template(21), _template(22)]);
        cats = result.sets[first.id]!;
        dogs = result.sets[second.id]!;
        return result;
      }),
    );
    final quiz = Quiz(
      id: 'q',
      name: 'Partyabend',
      description: 'd',
      category: 'c',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
      format: MemeFormat(sets: [cats.ref]),
    );
    final saved = <Quiz>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => mergeMemeSets(
                context,
                quizzes: [quiz],
                saveQuizzes: (changed) async => saved.addAll(changed),
                preselected: cats.id,
              ),
              child: const Text('los'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('los'));
    await tester.pumpAndSettle();

    final apply = find.byKey(const ValueKey('meme-merge-apply'));
    bool enabled() => tester.widget<FilledButton>(apply).onPressed != null;
    await tester.enterText(
      find.byKey(const ValueKey('meme-merge-name')),
      'Tiere',
    );
    await tester.pumpAndSettle();
    expect(enabled(), isFalse, reason: 'only one set chosen');
    final box = find.byKey(ValueKey('meme-merge-${dogs.id}'));
    await tester.ensureVisible(box);
    await tester.pumpAndSettle();
    await tester.tap(box);
    await tester.pumpAndSettle();
    expect(find.textContaining('hat 3 Vorlagen. 1 kamen'), findsOneWidget);
    expect(find.textContaining('Partyabend'), findsOneWidget);
    expect(enabled(), isTrue);
    await tester.tap(apply);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();

    final merged = access.library.value!.sets.values.single;
    expect(merged.name, 'Tiere');
    expect(merged.imageIds, hasLength(3));
    expect((saved.single.format as MemeFormat).sets, [merged.ref]);
    expect(find.text('Meme-Sets zusammengefasst: „Tiere“'), findsOneWidget);
  });
}
