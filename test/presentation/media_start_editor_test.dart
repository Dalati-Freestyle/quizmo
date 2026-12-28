/// The start time field of the media editor (#172).
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/quizmaster/editor/media_editor.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('a typed start is kept, a wrong one refused', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var media = <MediaAttachment>[
      AudioAttachment(
        asset: MediaAsset(id: 'a' * 64, mimeType: 'audio/mpeg'),
        caption: 'Lied',
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: MediaEditor(
              media: media,
              title: 'Medien',
              onChanged: (next) => media = next,
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    final field = find.byKey(const ValueKey('media-start'));
    Future<void> enter(String text) async {
      await tester.enterText(field, text);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump(const Duration(seconds: 1));
    }

    await enter('1:23');
    expect(media.single.startSeconds, 83);
    await enter('eins');
    expect(media.single.startSeconds, 83);
    expect(find.textContaining('Eine Zeit wie 1:23'), findsOneWidget);
    await enter('');
    expect(media.single.startSeconds, 0);
    // The other settings of the medium stay.
    await enter('0:10');
    await tester.enterText(find.byType(TextFormField), '20');
    final audio = media.single as AudioAttachment;
    expect(audio.playbackLimitSeconds, 20);
    expect(audio.startSeconds, 10);
    expect(audio.caption, 'Lied');
    await tester.pump(const Duration(seconds: 40));
  });
}
