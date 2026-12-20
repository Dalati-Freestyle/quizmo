/// What a player reads while waiting in the host's join line (#152).
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/protocol/messages.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:quizmo/presentation/player/join_queue_notice.dart';

void main() {
  testWidgets('the notice names the place and, once known, the wait', (
    tester,
  ) async {
    Future<void> show(JoinQueuedMessage queue) => tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        home: Scaffold(body: JoinQueueNotice(queue)),
      ),
    );

    await show(const JoinQueuedMessage(position: 42));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('join-queue-notice')), findsOneWidget);
    expect(find.textContaining('42'), findsOneWidget);

    // 300 ms read as "about 1 s", never as "0 s".
    await show(const JoinQueuedMessage(position: 7, waitMillis: 300));
    await tester.pumpAndSettle();
    final text = tester.widget<Text>(find.textContaining('7')).data!;
    expect(text, contains('1 s'));
    expect(text, isNot(contains(' 0 s')));
  });
}
