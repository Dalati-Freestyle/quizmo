/// Choosing, cropping and showing the own picture (#167).
library;

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/core/engine/player_avatars.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/common/player_avatar.dart';
import 'package:quizmo/presentation/common/scoreboard_view.dart';
import 'package:quizmo/presentation/settings/avatar_settings.dart';

/// A wide photo, left half red and right half blue, with camera data.
Uint8List _photo() {
  final image = img.Image(width: 800, height: 400);
  img.fillRect(
    image,
    x1: 0,
    y1: 0,
    x2: 399,
    y2: 399,
    color: img.ColorRgb8(255, 0, 0),
  );
  img.fillRect(
    image,
    x1: 400,
    y1: 0,
    x2: 799,
    y2: 399,
    color: img.ColorRgb8(0, 0, 255),
  );
  image.exif.imageIfd['Make'] = 'Camera';
  return img.encodeJpg(image);
}

void main() {
  tearDown(() => AvatarSettings.useSettings(AvatarSettings()));

  test('the crop stays within the picture', () {
    const size = Size(800, 400);
    expect(
      const AvatarCrop().rectIn(size),
      const Rect.fromLTWH(200, 0, 400, 400),
    );
    final corner = const AvatarCrop().copyWith(zoom: 99, x: 7, y: -3);
    expect(corner.zoom, AvatarCrop.maxZoom);
    expect(corner.rectIn(size), const Rect.fromLTWH(720, 0, 80, 80));
  });

  testWidgets('encodes anew: small, square, without camera data', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final raw = _photo();
      expect(plainJpegSize(raw), isNull, reason: 'it has EXIF');
      final codec = await ui.instantiateImageCodec(raw);
      final image = (await codec.getNextFrame()).image;
      final left = await encodeAvatar(image, const AvatarCrop().copyWith(x: 0));
      expect(left.length, lessThanOrEqualTo(PlayerAvatars.maxBytes));
      expect(plainJpegSize(left), (256, 256));
      expect(PlayerAvatars().store('p', left), isNotNull);
      final pixel = img.decodeJpg(left)!.getPixel(128, 128);
      expect(pixel.r, greaterThan(200));
      expect(pixel.b, lessThan(60));
    });
  });

  testWidgets('choose, crop by keyboard-friendly sliders, remove', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(340, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final settings = AvatarSettings(initial: Uint8List(0));
    settings.picture.value = null;
    AvatarSettings.useSettings(settings);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AvatarChoice(pick: () async => _photo())),
      ),
    );
    Future<void> waitFor(bool Function() done) async {
      for (var i = 0; i < 100 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await tester.tap(find.byKey(const ValueKey('settings-avatar-choose')));
    await waitFor(() => find.byType(AvatarCropDialog).evaluate().isNotEmpty);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    // Wide picture: only the sideways slider works at zoom 1.
    Slider slider(String name) =>
        tester.widget<Slider>(find.byKey(ValueKey('avatar-$name')));
    expect(slider('x').onChanged, isNotNull);
    expect(slider('y').onChanged, isNull);
    slider('zoom').onChanged!(2);
    await tester.pump();
    expect(slider('y').onChanged, isNotNull);
    await tester.tap(find.byKey(const ValueKey('avatar-take')));
    await waitFor(() => settings.picture.value != null);
    expect(plainJpegSize(settings.picture.value!), (256, 256));
    await tester.pump(const Duration(seconds: 2));
    await tester.tap(find.byKey(const ValueKey('settings-avatar-remove')));
    await tester.pump();
    expect(settings.picture.value, isNull);
  });

  testWidgets('the join switch leaves it at home for this session', (
    tester,
  ) async {
    final settings = AvatarSettings(initial: _photo());
    AvatarSettings.useSettings(settings);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: AvatarJoinSwitch())),
    );
    expect(settings.current, isNotNull);
    await tester.tap(find.byKey(const ValueKey('join-avatar')));
    await tester.pump();
    expect(settings.current, isNull);
    expect(settings.picture.value, isNotNull);
  });

  testWidgets('names get pictures or initials once somebody has one', (
    tester,
  ) async {
    final bytes = _photo();
    Future<void> show(String? avatarId) {
      final players = {
        'a': Player(id: 'a', name: 'Ada Lovelace', avatarId: avatarId),
        'b': const Player(id: 'b', name: 'ben'),
      };
      return tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AvatarScope(
              players: players,
              bytesOf: (id) => id == 'pic' ? bytes : null,
              child: ScoreboardView(
                game: GameState(
                  players: players,
                  scores: const ScoreState()
                      .withParticipant('a')
                      .withParticipant('b'),
                ),
              ),
            ),
          ),
        ),
      );
    }

    await show(null);
    expect(find.byType(AvatarCircle), findsNothing);
    await show('pic');
    await tester.pump();
    expect(find.byType(AvatarCircle), findsNWidgets(2));
    expect(find.text('B'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(AvatarCircle.initialsOf('  '), '?');
    expect(AvatarCircle.initialsOf('Ada King Lovelace'), 'AL');
  });
}
