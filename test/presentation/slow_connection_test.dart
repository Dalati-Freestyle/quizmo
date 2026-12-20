/// Connecting takes too long (#132): a hint after a few seconds while the
/// attempt goes on, and a failed first connection says what to check.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quizmo/core/net/quiz_client.dart';
import 'package:quizmo/presentation/common/slow_connection_hint.dart';
import 'package:quizmo/presentation/player/player_session_cubit.dart';
import 'package:quizmo/presentation/player/player_session_store.dart';

class _NoSession extends PlayerSessionStore {
  @override
  Future<SavedPlayerSession?> read() async => null;
  @override
  Future<void> save(SavedPlayerSession value) async {}
  @override
  Future<void> clear() async {}
}

void main() {
  Widget hint({required bool trying}) => MaterialApp(
    home: Scaffold(
      body: SlowConnectionHint(
        trying: trying,
        address: Uri.parse('http://192.168.1.20:8080'),
      ),
    ),
  );

  testWidgets('the hint shows after a while and goes with the attempt', (
    tester,
  ) async {
    await tester.pumpWidget(hint(trying: true));
    expect(find.byKey(const ValueKey('slow-connection-hint')), findsNothing);
    await tester.pump(SlowConnectionHint.defaultDelay);
    expect(find.byKey(const ValueKey('slow-connection-hint')), findsOneWidget);
    expect(find.textContaining('192.168.1.20:8080'), findsOneWidget);
    await tester.pumpWidget(hint(trying: false));
    expect(find.byKey(const ValueKey('slow-connection-hint')), findsNothing);
    // A new attempt starts the wait again.
    await tester.pumpWidget(hint(trying: true));
    await tester.pump(const Duration(seconds: 3));
    expect(find.byKey(const ValueKey('slow-connection-hint')), findsNothing);
    await tester.pump(const Duration(seconds: 6));
    expect(find.byKey(const ValueKey('slow-connection-hint')), findsOneWidget);
  });

  test('an unreachable host gives a message that says what to check', () async {
    final cubit = PlayerSessionCubit(
      store: _NoSession(),
      createClient: (host) => QuizClient(
        baseUri: host,
        httpClient: MockClient(
          (_) async => throw http.ClientException('Connection timed out'),
        ),
      ),
    );
    addTearDown(cubit.close);
    await cubit.connect(
      baseUri: Uri.parse('http://192.168.1.20:8080'),
      name: 'Ada',
    );
    expect(cubit.state.status, QuizClientStatus.failed);
    expect(cubit.state.error, PlayerSessionCubit.unreachableMessage);
  });
}
