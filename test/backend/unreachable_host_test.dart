/// A TV runs unattended: a host that is away for a while must not end its
/// attempts to reconnect.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/backend/embedded_server.dart';
import 'package:quizmo/backend/relay_host.dart';
import 'package:quizmo/core/data/sample_quiz.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/net/quiz_client.dart';
import 'package:quizmo/presentation/spectator/spectator_session_cubit.dart';

void main() {
  test('watching an unreachable host fails instead of hanging', () async {
    final port = await _freePort();
    final client = QuizClient(baseUri: Uri.parse('http://127.0.0.1:$port'));
    await expectLater(
      client.watch().timeout(const Duration(seconds: 15)),
      throwsA(isNot(isA<TimeoutException>())),
    );
    await client.dispose().timeout(const Duration(seconds: 5));
  });

  test('hosting over an unreachable relay reports the failure', () async {
    final port = await _freePort();
    final engine = QuizEngineBloc(
      questionBank: sampleQuestionBank,
      teams: sampleTeams,
    );
    addTearDown(engine.close);
    final relay = RelayHost(
      engine: engine,
      origin: Uri.parse('http://127.0.0.1:$port'),
    );
    await expectLater(
      relay.start().timeout(const Duration(seconds: 20)),
      throwsA(isNot(isA<TimeoutException>())),
    );
    await relay.dispose().timeout(const Duration(seconds: 5));
  });

  test('a TV finds the host again after several failed attempts', () async {
    final port = await _freePort();
    final cubit = SpectatorSessionCubit(
      baseUri: Uri.parse('http://127.0.0.1:$port'),
      reconnectDelay: const Duration(milliseconds: 20),
    );
    addTearDown(cubit.close);
    final failedTwice = cubit.stream.firstWhere(
      (state) => state.reconnectAttempt >= 2,
    );
    unawaited(cubit.start());
    await failedTwice.timeout(const Duration(seconds: 30));

    final engine = QuizEngineBloc(
      questionBank: sampleQuestionBank,
      teams: sampleTeams,
    );
    addTearDown(engine.close);
    final server = EmbeddedServer(engine: engine, serverName: 'Back again');
    addTearDown(server.dispose);
    final connected = cubit.stream.firstWhere((state) => state.isConnected);
    await server.start(port: port);
    expect(
      (await connected.timeout(const Duration(seconds: 30))).serverName,
      'Back again',
    );
  }, timeout: const Timeout(Duration(seconds: 90)));
}

Future<int> _freePort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}
