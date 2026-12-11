/// Suggested text boxes of meme templates (#116).
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/core/engine/meme_text_areas.dart';

void main() {
  test('white panels become boxes, top to bottom', () {
    // A dark picture with two white panels on the right (like Drake).
    final image = img.Image(width: 200, height: 200)
      ..clear(img.ColorRgb8(40, 60, 80));
    img.fillRect(
      image,
      x1: 105,
      y1: 5,
      x2: 195,
      y2: 95,
      color: img.ColorRgb8(255, 255, 255),
    );
    img.fillRect(
      image,
      x1: 105,
      y1: 105,
      x2: 195,
      y2: 195,
      color: img.ColorRgb8(250, 250, 250),
    );
    final boxes = suggestMemeTextBoxes(
      Uint8List.fromList(img.encodePng(image)),
    );
    expect(boxes, hasLength(2));
    expect(boxes.first.top, lessThan(boxes.last.top));
    expect(boxes.first.left, closeTo(0.53, 0.03));
    expect(boxes.first.right, closeTo(0.97, 0.03));
    expect(boxes.last.bottom, closeTo(0.97, 0.03));
  });

  test('photos without white areas get no suggestion', () {
    final image = img.Image(width: 120, height: 80);
    for (var y = 0; y < 80; y++) {
      for (var x = 0; x < 120; x++) {
        image.setPixelRgb(x, y, x * 2, y * 3, (x + y) % 200);
      }
    }
    expect(
      suggestMemeTextBoxes(Uint8List.fromList(img.encodePng(image))),
      isEmpty,
    );
    expect(suggestMemeTextBoxes(Uint8List.fromList([1, 2])), isEmpty);
  });
}
