/// Meme templates, sets, library and the Meme-Party format (#116, schema 27).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/core/data/quiz_import_export.dart';
import 'package:quizmo/core/models/models.dart';

MemeImage meme(int seed, {List<MemeTextBox> boxes = const []}) => MemeImage(
  asset: MediaAsset.upload(
    Uint8List.fromList(img.encodePng(img.Image(width: 4 + seed, height: 3))),
    'png',
  ),
  name: 'meme$seed',
  boxes: boxes,
);

void main() {
  test('text boxes round-trip and are validated', () {
    const box = MemeTextBox(
      left: 0.1,
      top: 0.2,
      right: 0.6,
      bottom: 0.4,
      rotation: 10,
      align: MemeTextAlign.left,
      style: MemeTextStyle.plainDark,
      hint: 'Was Drake ablehnt',
      defaultText: 'Nein',
    );
    expect(MemeTextBox.fromJson(box.toJson()), box);
    expect(
      const MemeTextBox(
        left: 0.5,
        top: 0,
        right: 0.4,
        bottom: 1,
      ).validationErrors,
      isNotEmpty,
    );
    expect(
      () => MemeTextBox.fromJson({...box.toJson(), 'style': 'comic'}),
      throwsA(isA<JsonContractException>()),
    );
    // The font: Roboto unless chosen, written only when chosen.
    expect(box.font, MemeFont.roboto);
    expect(box.toJson().containsKey('font'), isFalse);
    final impact = box.copyWith(font: MemeFont.impact);
    expect(MemeTextBox.fromJson(impact.toJson()).font, MemeFont.impact);
    expect(
      () => MemeTextBox.fromJson({...box.toJson(), 'font': 'papyrus'}),
      throwsA(isA<JsonContractException>()),
    );
    final moved = box.movedBy(0.8, -1);
    expect(moved.right, 1);
    expect(moved.top, 0);
    expect(moved.width, closeTo(box.width, 1e-9));
  });

  test('removed and empty boxes are not shown (#140)', () {
    const boxes = MemeTextBox.classic;
    final top = boxes.first;
    final withDefault = boxes[1].copyWith(defaultText: 'Standard');
    expect(memeShownTexts([top, withDefault], ['', ''], const []), [
      (withDefault, 'Standard'),
    ]);
    expect(
      memeShownTexts([top, withDefault], ['Oben', ''], const [], removed: {1}),
      [(top, 'Oben')],
    );
    expect(
      memeShownTexts([top], ['Oben'], [MemeExtraText(box: top, text: '  ')]),
      [(top, 'Oben')],
    );
  });

  test('an entry keeps its removed boxes and checks them', () {
    const entry = MemeEntry(imageId: 'i', texts: ['a'], removedBoxes: {1});
    expect(MemeEntry.fromJson(entry.toJson()), entry);
    expect(entry.problems(2, 0), isEmpty);
    expect(entry.problems(1, 0), isNotEmpty);
    expect(entry.withAuthor('p').removedBoxes, {1});
  });

  test('own boxes change width and height on their own (#140)', () {
    const box = MemeTextBox(left: 0.2, top: 0.2, right: 0.5, bottom: 0.4);
    final wider = box.resizedBy(0.1, 0);
    expect(wider.width, closeTo(0.4, 1e-9));
    expect(wider.height, closeTo(box.height, 1e-9));
    final tiny = box.resizedBy(-1, -1);
    expect(tiny.width, closeTo(MemeTextBox.minWidth, 1e-9));
    expect(tiny.height, closeTo(MemeTextBox.minHeight, 1e-9));
    // At the edge of the picture the box grows to the other side.
    const edge = MemeTextBox(left: 0.7, top: 0.8, right: 1, bottom: 1);
    final grown = edge.resizedBy(0.1, 0.1);
    expect(grown.right, 1);
    expect(grown.bottom, 1);
    expect(grown.width, closeTo(0.4, 1e-9));
    expect(grown.height, closeTo(0.3, 1e-9));
  });

  test('untagged templates play with the classic boxes', () {
    final image = meme(1);
    expect(image.isTagged, isFalse);
    expect(image.effectiveBoxes, MemeTextBox.classic);
    expect(image.id, image.asset.id);
    final restored = MemeImage.fromJson(image.toJson());
    expect(restored, image);
    expect(image.withoutData().asset.data, isNull);
  });

  test('SVG is no meme template', () {
    final svg = MediaAsset.upload(
      Uint8List.fromList(utf8.encode('<svg xmlns="x"></svg>')),
      'svg',
    );
    expect(MemeImage(asset: svg).validationErrors, isNotEmpty);
  });

  group('library', () {
    final random = math.Random(3);

    test('sets keep their id; adding or removing changes the version', () {
      var (library, set) = const MemeLibrary().createSet(
        ' classic ',
        random: random,
      );
      expect(set.name, 'classic');
      library = library.addToSet(set.id, [meme(1), meme(2)], random: random);
      final first = library.sets[set.id]!;
      expect(first.imageIds, hasLength(2));
      expect(first.versionId, isNot(set.versionId));

      // The same picture again changes nothing.
      expect(library.addToSet(set.id, [meme(1)], random: random), library);

      library = library.renameSet(set.id, 'Klassiker');
      expect(library.sets[set.id]!.versionId, first.versionId);

      library = library.removeFromSet(set.id, {meme(1).id}, random: random);
      final second = library.sets[set.id]!;
      expect(second.id, set.id);
      expect(second.versionId, isNot(first.versionId));
      expect(second.imageIds, [meme(2).id]);
    });

    test('a picture is stored once and keeps its boxes in every set', () {
      const box = MemeTextBox(left: 0, top: 0, right: 0.5, bottom: 0.5);
      var (library, a) = const MemeLibrary().createSet('a', random: random);
      final MemeSet b;
      (library, b) = library.createSet('b', random: random);
      library = library
          .addToSet(a.id, [
            meme(1, boxes: [box]),
          ], random: random)
          .addToSet(b.id, [meme(1)], random: random);
      expect(library.images, hasLength(1));
      expect(library.images[meme(1).id]!.boxes, [box]);
      expect(library.setsUsing(meme(1).id), {a.id, b.id});
    });

    test('an own picture comes in with its boxes, never with texts (#206)', () {
      const box = MemeTextBox(left: 0.1, top: 0.1, right: 0.5, bottom: 0.3);
      final own = meme(77);
      final (first, created) = const MemeLibrary().withOwnTemplate(own, const [
        box,
      ], newSetName: 'Eigene Memes');
      expect(created.name, 'Eigene Memes');
      expect(first.imagesOf(created).single.boxes, const [box]);

      // Into a known set: the set gets a new version, the picture its boxes.
      final (second, grown) = first.withOwnTemplate(
        meme(78),
        MemeTextBox.classic,
        setId: created.id,
        newSetName: 'unused',
      );
      expect(second.sets, hasLength(1));
      expect(grown.imageIds, hasLength(2));
      expect(grown.versionId, isNot(created.versionId));
      // Nobody touched the standard boxes: the template stays untagged.
      expect(second.imagesOf(grown).last.isTagged, isFalse);
    });

    test('missing versions, trash and purge', () {
      var (library, set) = const MemeLibrary().createSet('a', random: random);
      library = library.addToSet(set.id, [meme(1)], random: random);
      final ref = library.sets[set.id]!.ref;
      expect(library.has(ref), isTrue);
      expect(library.missing([set.ref]), [set.ref]);

      library = library.trashSet(set.id);
      expect(library.sets, isEmpty);
      expect(library.images, hasLength(1));
      library = library.restoreSet(set.id);
      expect(library.has(ref), isTrue);

      library = library.trashSet(set.id).purgeTrash();
      expect(library.images, isEmpty);
      expect(library.trashedSets, isEmpty);
    });

    test('duplicates are replaced by the kept picture in every set', () {
      var (library, a) = const MemeLibrary().createSet('a', random: random);
      final MemeSet b;
      (library, b) = library.createSet('b', random: random);
      library = library
          .addToSet(a.id, [meme(1), meme(2)], random: random)
          .addToSet(b.id, [meme(2)], random: random);
      final before = library.sets[b.id]!.versionId;
      library = library.replaceImages({meme(2).id: meme(1).id}, random: random);
      expect(library.sets[a.id]!.imageIds, [meme(1).id]);
      expect(library.sets[b.id]!.imageIds, [meme(1).id]);
      expect(library.sets[b.id]!.versionId, isNot(before));
    });

    test('the library round-trips', () {
      var (library, set) = const MemeLibrary().createSet('a', random: random);
      library = library.addToSet(set.id, [meme(1), meme(2)], random: random);
      expect(MemeLibrary.decode(library.encode()), library);
    });
  });

  group('Meme-Party format', () {
    Quiz base() => parseQuizImport(
      File('test/fixtures/quiz_v25_with_media.quizmo.json').readAsStringSync(),
    );

    Quiz memeQuiz() => base().copyWith(
      questions: const [],
      teams: const [],
      jokers: const [],
      slides: const [],
      format: const MemeFormat(
        sets: [MemeSetRef(id: 'set-1', versionId: 'v-1', name: 'classic')],
        rounds: 3,
        rerolls: 30,
      ),
    );

    test('round-trips through the current schema', () {
      final quiz = memeQuiz();
      expect(quiz.validationErrors(), isEmpty);
      final exported = exportQuizJson(quiz);
      expect(jsonDecode(exported)['schemaVersion'], Quiz.currentSchemaVersion);
      expect(parseQuizImport(exported), quiz);
    });

    test('schema 26 cannot carry a Meme-Party', () {
      final json = memeQuiz().toJson()..['schemaVersion'] = 26;
      expect(() => parseQuizImport(jsonEncode(json)), throwsA(anything));
    });

    test('needs sets and has no questions or teams', () {
      final empty = memeQuiz().copyWith(format: const MemeFormat());
      expect(empty.validationErrors(), isNotEmpty);
      final withQuestions = memeQuiz().copyWith(questions: base().questions);
      expect(
        withQuestions.validationErrors(),
        contains('Eine Meme-Party hat keine Fragen.'),
      );
      expect(
        const MemeFormat(
          sets: [MemeSetRef(id: 's', versionId: 'v', name: 'n')],
          rerolls: 1000,
        ).validationErrors,
        isNotEmpty,
      );
    });
  });
}
