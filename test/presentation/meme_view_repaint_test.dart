import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/memes/meme_view.dart';

/// Counts how often what lies above the picture is painted again.
class _CountingPainter extends CustomPainter {
  _CountingPainter(this.onPaint);
  final VoidCallback onPaint;

  @override
  void paint(Canvas canvas, Size size) => onPaint();

  @override
  bool shouldRepaint(_CountingPainter oldDelegate) => false;
}

void main() {
  // Loaded once for real: a font that arrives during a test asks for another
  // frame after its end.
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(ensureMemeFonts);

  testWidgets(
    'a new frame of an animated template does not repaint the texts above it',
    (tester) async {
      final template = MemeImage(
        asset: MediaAsset.upload(
          Uint8List.fromList(
            img.encodePng(
              img.Image(width: 80, height: 60)
                ..clear(img.ColorRgb8(30, 90, 30)),
            ),
          ),
          'png',
        ),
        name: 'moving',
      );
      var paints = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 320,
                child: MemeView(
                  imageId: template.id,
                  template: template,
                  boxes: MemeTextBox.classic,
                  texts: const ['OBEN', 'UNTEN'],
                  overlay: (context, size) => CustomPaint(
                    size: size,
                    painter: _CountingPainter(() => paints++),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(paints, greaterThan(0));

      // What an animated GIF or WebP does for every frame it shows.
      final picture = tester.renderObject<RenderImage>(find.byType(RawImage));
      final before = paints;
      for (var frame = 0; frame < 5; frame++) {
        picture.markNeedsPaint();
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(paints, before);
    },
  );
}
