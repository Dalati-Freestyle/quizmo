/// Where the app starts when this device played before (`app.dart`).
library;

import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quizmo/backend/embedded_server.dart';
import 'package:quizmo/core/data/sample_quiz.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/net/quiz_client.dart';
import 'package:quizmo/presentation/app.dart';
import 'package:quizmo/presentation/common/role_selection_page.dart';
import 'package:quizmo/presentation/player/player_page.dart';
import 'package:quizmo/presentation/player/player_session_cubit.dart';
import 'package:quizmo/presentation/player/player_session_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../helpers/memory_recovery_store.dart';
import '../helpers/mock_lan_discovery.dart';

Future<void> startApp(WidgetTester tester) async {
  mockLanDiscoveryUnavailable();
  await tester.pumpWidget(QuizmoApp(recoveryStore: MemoryRecoveryStore()));
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Closes the page and lets its timers run out.
Future<void> stopApp(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(minutes: 1));
}

void main() {
  final room = Uri.parse('https://quiz.example.com/rooms/abc?session=s');
  SavedPlayerSession saved(Uri host) =>
      SavedPlayerSession(host: host, name: 'Ada', playerId: 'p', token: 't');

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  for (final (status, use, playing) in [
    (200, SavedSessionUse.playing, true),
    // The server restarts: the player page waits for the room.
    (503, SavedSessionUse.playing, true),
    (410, SavedSessionUse.playing, false),
    (200, SavedSessionUse.menu, false),
    (200, SavedSessionUse.closed, false),
  ]) {
    testWidgets('room answers $status, last left as ${use.name}: '
        '${playing ? 'goes on' : 'main menu'}', (tester) async {
      await PlayerSessionStore().save(saved(room).usedAs(use));
      await http.runWithClient(
        () => startApp(tester),
        () => MockClient((request) async => http.Response('{}', status)),
      );
      expect(find.byType(PlayerPage), playing ? findsOneWidget : findsNothing);
      expect(
        find.byType(RoleSelectionPage),
        playing ? findsNothing : findsOneWidget,
      );
      if (status == 410) {
        expect(
          (await PlayerSessionStore().read())!.use,
          SavedSessionUse.closed,
        );
      }
      await stopApp(tester);
    });
  }

  testWidgets('a host in the LAN that is gone leads to the main menu', (
    tester,
  ) async {
    await PlayerSessionStore().save(
      saved(Uri.parse('http://192.168.2.9:8080')),
    );
    await http.runWithClient(
      () => startApp(tester),
      () => MockClient((request) async => throw http.ClientException('gone')),
    );
    expect(find.byType(RoleSelectionPage), findsOneWidget);
    await stopApp(tester);
  });

  test('a session saved by an older version counts as running', () async {
    await SharedPreferencesAsync().setString(
      'quizmo.player-session.v1',
      '{"host":"$room","name":"Ada","playerId":"p","token":"t"}',
    );
    expect((await PlayerSessionStore().read())!.use, SavedSessionUse.playing);
  });

  test('leaving for the main menu and a closed room are remembered', () async {
    HttpOverrides.global = null;
    final engine = QuizEngineBloc(questionBank: sampleQuestionBank);
    final server = EmbeddedServer(engine: engine);
    addTearDown(() async {
      await server.dispose();
      await engine.close();
    });
    final host = (await server.start(port: 0)).loopbackUri;
    expect((await askForGame(host)).open, isTrue);

    Future<PlayerSessionCubit> join() async {
      final cubit = PlayerSessionCubit();
      await cubit.connect(baseUri: host, name: 'Ada');
      expect(cubit.state.status, QuizClientStatus.connected);
      return cubit;
    }

    Future<SavedSessionUse> use() async =>
        (await PlayerSessionStore().read())!.use;

    final first = await join();
    final id = first.state.playerId;
    expect(await use(), SavedSessionUse.playing);
    await first.close();
    expect(await use(), SavedSessionUse.menu);

    // "Join as a player" goes back into it, as the same player.
    final second = PlayerSessionCubit();
    await second.restore();
    expect(second.state.playerId, id);
    expect(await use(), SavedSessionUse.playing);

    await server.stop();
    for (var i = 0; i < 100 && await use() != SavedSessionUse.closed; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(await use(), SavedSessionUse.closed);
    await second.close();
    expect(await use(), SavedSessionUse.closed);
    expect((await askForGame(host)).open, isFalse);
  });
}
