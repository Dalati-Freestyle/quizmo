/// Reading room codes and TV codes in Quizmo (#228).
library;


import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quizmo/core/crypto/session_code.dart';
import 'package:quizmo/core/crypto/streaming_aead.dart';
import 'package:quizmo/core/net/room_keys.dart';
import 'package:quizmo/presentation/common/qr_picture.dart';
import 'package:quizmo/presentation/room_code/read_code_dialog.dart';
import 'package:quizmo/presentation/room_code/room_code_actions.dart';
import 'package:quizmo/presentation/room_code/room_code_card.dart';

final _server = Uri.parse('https://quiz.example.com');
const _roomId = 'AbCdEfGhIjKlMnOpQrStUvWxYz012345';
final _address = Uri.parse('$_server/rooms/$_roomId?sealed=1');

void main() {
  tearDown(RoomKeys.reset);

  Future<Uri? Function()> open(WidgetTester tester, {Uri? room}) async {
    Uri? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async =>
                result = await enterRoomCode(context, room: room),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return () => result;
  }

  testWidgets('Ctrl+V takes the screenshot out of the clipboard', (
    tester,
  ) async {
    final code = RoomCode(server: _server, room: _roomId, key: randomBytes(32));
    final picture = (await tester.runAsync(() => drawQrPicture(code.text)))!;
    pasteCodePicture = () async => picture;
    addTearDown(() => pasteCodePicture = () async => null);
    final result = await open(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    // The picture is read off the UI.
    for (var i = 0; i < 100 && result() == null; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(result(), _address);
    expect(RoomKeys.of(_address), code.key);
  });

  testWidgets('the text works too; wrong codes say what is wrong', (
    tester,
  ) async {
    pasteCodePicture = () async => null;
    final result = await open(tester, room: _address);
    Future<void> enter(String text) async {
      await tester.enterText(
        find.byKey(const ValueKey('read-code-text')),
        text,
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }

    String problem() => tester
        .widget<Text>(find.byKey(const ValueKey('read-code-problem')))
        .data!;

    await enter('https://example.com');
    expect(problem(), contains('kein Code'));
    await enter(ScreenCode.random(server: _server, room: _roomId).text);
    expect(problem(), contains('eines TVs'));
    await enter(
      RoomCode(
        server: _server,
        room: _roomId.toLowerCase(),
        key: randomBytes(32),
      ).text,
    );
    expect(problem(), contains('anderen Raum'));
    expect(RoomKeys.of(_address), isNull);
    final key = randomBytes(32);
    await enter(RoomCode(server: _server, room: _roomId, key: key).text);
    expect(result(), _address);
    expect(RoomKeys.of(_address), key);
  });

  testWidgets('the code alone opens a server with a password', (tester) async {
    final access = 'a' * 40;
    final code = RoomCode(
      server: _server,
      room: _roomId,
      key: randomBytes(32),
      access: access,
    );
    final result = await open(tester);
    await tester.enterText(
      find.byKey(const ValueKey('read-code-text')),
      code.text,
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    final address = result()!;
    expect(address.path, '/rooms/$_roomId');
    expect(address.queryParameters, {'quizmo_key': access, 'sealed': '1'});
    // The address of the invitation gives the same code again.
    expect(roomCodeOf(address), code);
  });

  testWidgets('a typed address without the access key gets it', (tester) async {
    final access = 'b' * 40;
    final result = await open(tester, room: _address);
    await tester.enterText(
      find.byKey(const ValueKey('read-code-text')),
      RoomCode(
        server: _server,
        room: _roomId,
        key: randomBytes(32),
        access: access,
      ).text,
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(result()!.queryParameters, {'quizmo_key': access, 'sealed': '1'});
  });

  testWidgets('an empty clipboard and a picture without a code are explained', (
    tester,
  ) async {
    pasteCodePicture = () async => null;
    pickCodePicture = () async => Uint8List.fromList([1, 2, 3]);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => null,
    );
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('read-code-paste')));
    await tester.pumpAndSettle();
    expect(find.textContaining('weder ein Bild noch ein Code'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('read-code-choose')));
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(find.textContaining('kein QR-Code zu erkennen'), findsOneWidget);
  });

  testWidgets('the card shows the code but never its text on the screen', (
    tester,
  ) async {
    final code = RoomCode(server: _server, room: _roomId, key: randomBytes(32));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: RoomCodeCard(code))),
      ),
    );
    expect(find.bySemanticsLabel('QR-Code mit dem Raum-Code'), findsOneWidget);
    expect(find.textContaining('QUIZMO-ROOM'), findsNothing);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await tester.tap(find.byKey(const ValueKey('room-code-text')));
    await tester.pump();
    expect(SessionCode.tryParse(copied!), code);
  });
}
