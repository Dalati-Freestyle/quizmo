/// The dialog that merges meme sets (#198).
library;

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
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

  testWidgets('many sets: name and result stay in sight, the name is ready', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(533, 662);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    MemeSet set(String id, int count) => MemeSet(
      id: id,
      versionId: 'v',
      name: id,
      imageIds: [for (var i = 0; i < count; i++) 'image$i'],
    );
    // Every smaller set is completely in the larger ones.
    var library = const MemeLibrary();
    for (var i = 1; i <= 12; i++) {
      library = library.withSet(set('set$i', i));
    }
    ({Set<String> ids, String name})? choice;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => choice = await showDialog(
                context: context,
                builder: (_) =>
                    MemeMergeDialog(library: library, quizzes: const []),
              ),
              child: const Text('los'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('los'));
    await tester.pumpAndSettle();
    final name = find.byKey(const ValueKey('meme-merge-name'));
    final apply = find.byKey(const ValueKey('meme-merge-apply'));
    String text() => tester.widget<TextField>(name).controller!.text;
    bool enabled() => tester.widget<FilledButton>(apply).onPressed != null;
    expect(name.hitTestable(), findsOneWidget);
    expect(find.text('Wähle mindestens zwei Sets.'), findsOneWidget);
    Future<void> tick(String id) async {
      final box = find.byKey(ValueKey('meme-merge-$id'));
      await tester.ensureVisible(box);
      await tester.pumpAndSettle();
      await tester.tap(box);
      await tester.pumpAndSettle();
    }

    await tick('set3');
    await tick('set12');
    // Two ticks are enough.
    expect(text(), 'set12');
    expect(enabled(), isTrue);
    expect(find.textContaining('hat 12 Vorlagen. 3 kamen'), findsOneWidget);
    expect(
      find.textContaining('„set3“ steckt schon komplett in „set12“'),
      findsOneWidget,
    );
    await tester.enterText(name, '');
    await tester.pumpAndSettle();
    expect(enabled(), isFalse);
    expect(find.text('Gib dem neuen Set einen Namen.'), findsOneWidget);
    // A typed name is never replaced, and the keyboard keeps its field.
    await tester.enterText(name, 'Alle');
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(text(), 'Alle');
    expect(
      tester
          .state<EditableTextState>(find.byType(EditableText))
          .widget
          .focusNode
          .hasFocus,
      isTrue,
    );
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    await tick('set5');
    expect(text(), 'Alle');
    await tester.tap(apply);
    await tester.pumpAndSettle();
    expect(choice!.name, 'Alle');
    expect(choice!.ids, {'set3', 'set5', 'set12'});
  });
}
