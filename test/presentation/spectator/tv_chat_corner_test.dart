/// The TV chat shows at most the last five messages and disappears five
/// seconds after the newest one.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/common/host_clock.dart';
import 'package:quizmo/presentation/spectator/tv_social.dart';

void main() {
  testWidgets('last five messages, hidden five seconds after the newest', (
    tester,
  ) async {
    var now = 100 * 1000000;
    final entries = [
      for (var i = 1; i <= 7; i++)
        ChatEntry(
          id: '$i',
          playerId: 'p',
          name: 'chrome',
          text: 'message $i',
          atMicros: now - (7 - i) * 1000,
        ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HostClock(
            nowMicros: () => now,
            child: TvChatCorner(game: const GameState(), entries: entries),
          ),
        ),
      ),
    );
    expect(find.textContaining('message 1'), findsNothing);
    expect(find.textContaining('message 2'), findsNothing);
    for (var i = 3; i <= 7; i++) {
      expect(find.textContaining('message $i'), findsOneWidget);
    }
    now += 5 * 1000000;
    await tester.pump(const Duration(seconds: 5));
    expect(find.byKey(const ValueKey('tv-chat-corner')), findsNothing);
  });
}
