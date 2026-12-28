/// Cropped memes (#214): the picture stays whole, boxes keep their place.
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/core/data/meme_archive.dart';
import 'package:quizmo/core/data/meme_gif.dart';
import 'package:quizmo/core/data/meme_import.dart';
import 'package:quizmo/core/engine/meme_cleanup.dart';
import 'package:quizmo/core/models/models.dart';

const _box = MemeTextBox(left: 0.5, top: 0.5, right: 0.7, bottom: 0.6);
const _crop = MemeCrop(left: 0.4, top: 0.4, right: 0.9, bottom: 0.8);

MemeImage _image({List<MemeTextBox> boxes = const [_box], MemeCrop? crop}) =>
    MemeImage(
      asset: MediaAsset.upload(
        Uint8List.fromList(img.encodePng(img.Image(width: 200, height: 100))),
        'png',
      ),
      name: 'test',
      boxes: boxes,
      crop: crop,
    );

Matcher _near(double left, double top, double right, double bottom) =>
    isA<MemeTextBox>()
        .having((b) => b.left, 'left', closeTo(left, 0.0002))
        .having((b) => b.top, 'top', closeTo(top, 0.0002))
        .having((b) => b.right, 'right', closeTo(right, 0.0002))
        .having((b) => b.bottom, 'bottom', closeTo(bottom, 0.0002));

void main() {
  test('boxes keep their place on the picture, there and back', () {
    final cropped = remapMemeBoxes(const [_box], to: _crop);
    expect(cropped.single, _near(0.2, 0.25, 0.6, 0.5));
    expect(
      remapMemeBoxes(cropped, from: _crop).single,
      _near(0.5, 0.5, 0.7, 0.6),
    );
  });

  test('a box outside of the crop moves to its edge and stays valid', () {
    final moved = remapMemeBoxes(const [
      MemeTextBox(left: 0, top: 0, right: 1, bottom: 0.1),
      MemeTextBox(left: 0.95, top: 0.9, right: 1, bottom: 1),
    ], to: _crop);
    for (final box in moved) {
      expect(box.validationErrors, isEmpty);
    }
    expect(moved.first.top, 0);
    expect(moved.last.bottom, closeTo(1, 0.0001));
  });

  test('the frame stays on the picture and never gets too small', () {
    expect(_crop.movedBy(5, -5).problem, isNull);
    for (final (atLeft, atTop) in const [(true, true), (false, false)]) {
      final tiny = _crop.withCornerMoved(
        atLeft ? 1 : -1,
        atTop ? 1 : -1,
        atLeft: atLeft,
        atTop: atTop,
      );
      expect(tiny.problem, isNull);
      expect(tiny.width, closeTo(MemeCrop.minSide, 0.0001));
    }
    expect(
      const MemeCrop(left: 0.5, top: 0, right: 0.5, bottom: 1).problem,
      isNotNull,
    );
  });

  test('untagged templates have the classic boxes on every crop', () {
    expect(_image(boxes: const []).boxesIn(_crop), MemeTextBox.classic);
  });

  test('a file holds the crop, and older apps find the boxes in place', () {
    final image = _image().withLayout(
      remapMemeBoxes(const [_box], to: _crop),
      _crop,
    );
    final json = image.toJson();
    final read = MemeImage.fromJson(json);
    expect(read.crop, _crop);
    expect(read.boxes.single, _near(0.2, 0.25, 0.6, 0.5));
    // An app without crops reads `boxes` and shows the whole picture.
    final old = (json['boxes']! as List).single as Map<String, Object?>;
    expect(MemeTextBox.fromJson(old), _near(0.5, 0.5, 0.7, 0.6));
    // All of the picture is no crop.
    expect(image.withLayout(const [], MemeCrop.full).crop, isNull);
  });

  test('an archive carries the crop; a different one is a conflict', () {
    final (lib, set) = const MemeLibrary().createSet('Set');
    final cropped = _image().withLayout(const [_box], _crop);
    final source = lib.addToSet(set.id, [cropped]);
    final archive = decodeMemeArchive(
      encodeMemeArchive(source, [source.sets[set.id]!]),
    );
    expect(archive.sets.single.images.single.crop, _crop);

    final other = source.withImage(_image());
    final plans = planMemeImport(other, archive);
    expect(plans.single.boxConflicts, hasLength(1));
    final id = cropped.id;
    expect(applyMemeImport(other, plans).images[id]!.crop, isNull);
    expect(
      applyMemeImport(
        other,
        plans,
        boxChoices: {id: MemeBoxChoice.imported},
      ).images[id]!.crop,
      _crop,
    );
  });

  test('a suggestion holds the crop, adds up and is applied with it', () {
    final template = _image();
    final boxes = MemeBoxSuggestion.boxesOf(template, const [], crop: _crop)!;
    expect(boxes.single, _near(0.2, 0.25, 0.6, 0.5));
    final at = DateTime.utc(2026, 12, 19);
    var feedback = const MemeTemplateFeedback()
        .withProposal(boxes, at, crop: _crop)
        .withProposal(boxes, at, crop: _crop)
        .withProposal(boxes, at);
    expect(feedback.proposals.map((p) => p.count), [2, 1]);
    feedback = MemeTemplateFeedback.fromJson(feedback.toJson());
    expect(feedback.proposals.first.crop, _crop);

    final (lib, set) = const MemeLibrary().createSet('Set');
    final library = lib
        .addToSet(set.id, [template])
        .withTemplateFeedback(template.id, feedback);
    final applied = library.applyProposal(
      template.id,
      feedback.proposals.first,
    );
    expect(applied.images[template.id]!.crop, _crop);
    expect(applied.feedback[template.id]!.proposals.single.crop, isNull);
  });

  test('the clean up keeps an edited crop over a break', () {
    final (lib, set) = const MemeLibrary().createSet('Set');
    final template = _image();
    final library = lib.addToSet(set.id, [template]);
    final session = MemeCleanup(memeCleanupQueue(library))
      ..edit(template.id, const [_box], crop: _crop);
    final resumed = MemeCleanup.resume(library, session.toJson())!;
    expect(resumed.crops, {template.id: _crop});
    final next = applyMemeCleanup(
      library,
      resumed,
      now: DateTime.utc(2026, 12, 19),
    );
    expect(next.images[template.id]!.crop, _crop);
    expect(next.images[template.id]!.boxes, const [_box]);
  });

  test('a result keeps the crop it was rated with', () {
    const entry = MemeEntry(imageId: 'x', crop: _crop);
    expect(MemeEntry.fromJson(entry.toJson()), entry);
    final cropped = _image().withLayout(const [_box], _crop);
    // As the template, the whole picture on purpose, and as rated.
    expect(memeEntryLayout(const MemeEntry(imageId: 'x'), cropped).crop, _crop);
    expect(
      memeEntryLayout(
        const MemeEntry(imageId: 'x', crop: MemeCrop.full),
        cropped,
      ).crop,
      isNull,
    );
    expect(
      memeEntryLayout(
        const MemeEntry(imageId: 'x'),
        cropped,
        boxes: const [_box],
      ).crop,
      isNull,
    );
  });

  test('an animated export shows only the crop', () {
    img.Image frame(int blue) {
      // Left half red, right half blue.
      final image = img.Image(width: 40, height: 20)
        ..clear(img.ColorRgb8(200, 0, 0))
        ..frameDuration = 100;
      return img.fillRect(
        image,
        x1: 20,
        y1: 0,
        x2: 39,
        y2: 19,
        color: img.ColorRgb8(0, 0, blue),
      );
    }

    final gif = img.encodeGif(frame(200)..addFrame(frame(250)));
    final out = composeMemeGif(
      gif,
      img.encodePng(img.Image(width: 20, height: 20, numChannels: 4)),
      crop: const MemeCrop(left: 0.5, top: 0, right: 1, bottom: 1),
    )!;
    final decoded = img.decodeGif(out)!;
    expect(decoded.numFrames, 2);
    expect((decoded.width, decoded.height), (20, 20));
    for (final shown in decoded.frames) {
      for (final x in const [1, 18]) {
        expect(shown.getPixel(x, 10).b, greaterThan(150));
        expect(shown.getPixel(x, 10).r, lessThan(60));
      }
    }
  });
}
