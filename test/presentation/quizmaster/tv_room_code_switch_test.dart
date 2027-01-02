/// The host switch "Raum-Code auf dem TV zeigen" (#228).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quizmo/backend/server_contract.dart';
import 'package:quizmo/core/crypto/streaming_aead.dart';
import 'package:quizmo/core/net/room_keys.dart';
import 'package:quizmo/presentation/app.dart';
import 'package:quizmo/presentation/quizmaster/dashboard_panels.dart';
import 'package:quizmo/presentation/quizmaster/host_server_cubit.dart';

void main() {
  final room = Uri.parse('https://quiz.example.com/rooms/${'r' * 32}?sealed=1');
  final tile = find.byKey(const ValueKey('tv-room-code-switch'));
  tearDown(RoomKeys.reset);

  Future<bool? Function()> show(WidgetTester tester) async {
    tester.view.physicalSize = const Size(700, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    bool? shown;
    await tester.pumpWidget(
      MaterialApp(
        theme: QuizmoApp.buildTheme(Brightness.light),
        home: Scaffold(
          body: SingleChildScrollView(
            child: ServerControlPanel(
              state: HostServerState(
                status: HostServerStatus.running,
                endpoint: ServerEndpoint(
                  port: 443,
                  addresses: const ['quiz.example.com'],
                  publicUri: room,
                ),
              ),
              connectedPlayers: 0,
              onStart: () {},
              onStop: () {},
              onTvRoomCode: (value) => shown = value,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return () => shown;
  }

  testWidgets('is off at first and says who can join then', (tester) async {
    RoomKeys.use(room, randomBytes(32));
    final shown = await show(tester);
    expect(tester.widget<SwitchListTile>(tile).value, isFalse);
    expect(find.textContaining('auch in einem Stream'), findsOneWidget);
    await tester.tap(tile);
    expect(shown(), isTrue);
  });

  testWidgets('a room without encryption has no such switch', (tester) async {
    await show(tester);
    expect(tile, findsNothing);
  });
}
