/// What the TV lobby says about joining without a camera.
library;

import 'dart:ui' show ImageByteFormat;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:quizmo/core/crypto/session_code.dart';
import 'package:quizmo/core/crypto/streaming_aead.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/quiz_client.dart';
import 'package:quizmo/core/net/room_keys.dart';
import 'package:quizmo/presentation/common/qr_picture.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:quizmo/presentation/spectator/spectator_session_cubit.dart';
import 'package:quizmo/presentation/spectator/tv_page.dart';

void main() {
  Future<void> show(
    WidgetTester tester,
    String uri, {
    GameState game = const GameState(),
    Key? key,
  }) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('de'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        home: Scaffold(
          body: RepaintBoundary(
            key: key,
            child: TvScreen(
              state: SpectatorSessionState(
                status: QuizClientStatus.connected,
                game: game,
              ),
              joinUri: Uri.parse(uri),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a LAN host is typed in', (tester) async {
    await show(tester, 'http://192.168.1.42:8080/?session=x');
    expect(find.text('192.168.1.42:8080'), findsOneWidget);
  });

  testWidgets('the start page of an internet server is no way into the room', (
    tester,
  ) async {
    await show(tester, 'https://quiz.example.com/rooms/abc?session=x');
    expect(find.text('quiz.example.com'), findsNothing);
    expect(
      find.text('oder den Einladungslink der Spielleitung öffnen'),
      findsOneWidget,
    );
  });

  group('encrypted room', () {
    const room = 'AbCdEfGhIjKlMnOpQrStUvWxYz012345';
    final access = 'k' * 128;
    final address =
        'https://quiz.example.com/rooms/$room?quizmo_key=$access&sealed=1';
    final key = randomBytes(32);
    final code = RoomCode(
      server: Uri.parse('https://quiz.example.com'),
      room: room,
      key: key,
      access: access,
    );
    tearDown(RoomKeys.reset);

    testWidgets('the room code is shown only when the host wants it', (
      tester,
    ) async {
      RoomKeys.use(Uri.parse(address), key);
      await show(tester, address);
      expect(find.text('Raum-Code'), findsNothing);
      expect(find.byType(QrImageView), findsOneWidget);

      for (final game in [
        const GameState(tvRoomCode: true),
        // Beside the board before its first question.
        const GameState(
          tvRoomCode: true,
          jeopardy: JeopardyState(
            board: JeopardyBoard(
              rowPoints: [100],
              categories: [
                JeopardyCategory(
                  name: 'A',
                  cells: [JeopardyCell(questionId: 'q')],
                ),
              ],
            ),
          ),
        ),
      ]) {
        await show(tester, address, game: game);
        expect(tester.takeException(), isNull);
        expect(find.byType(QrImageView), findsNWidgets(2));
        expect(find.text('Einladung'), findsOneWidget);
        expect(find.text('Raum-Code'), findsOneWidget);
        expect(
          find.bySemanticsLabel('QR-Code mit dem Raum-Code'),
          findsOneWidget,
        );
      }
    });

    testWidgets('both codes can be read from a picture of the TV', (
      tester,
    ) async {
      RoomKeys.use(Uri.parse(address), key);
      const screen = ValueKey('screen');
      await show(
        tester,
        address,
        game: const GameState(tvRoomCode: true),
        key: screen,
      );
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(screen),
      );
      final texts = await tester.runAsync(() async {
        final image = await boundary.toImage();
        final png = await image.toByteData(format: ImageByteFormat.png);
        image.dispose();
        return decodeQrTexts(png!.buffer.asUint8List());
      });
      // The invitation never holds the key of the room.
      expect(texts, unorderedEquals([address, code.text]));
      expect(address, isNot(contains(code.text.split('|')[4])));
    });

    testWidgets('a screen without the key, or in the LAN, shows none', (
      tester,
    ) async {
      const game = GameState(tvRoomCode: true);
      await show(tester, address, game: game);
      expect(find.text('Raum-Code'), findsNothing);
      await show(tester, 'http://192.168.1.42:8080/?session=x', game: game);
      expect(find.text('Raum-Code'), findsNothing);
      expect(find.text('192.168.1.42:8080'), findsOneWidget);
    });
  });
}
