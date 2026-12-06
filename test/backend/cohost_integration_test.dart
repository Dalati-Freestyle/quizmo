/// Co-host remote control over the real WebSocket server (#98).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/backend/embedded_server.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/quiz_client.dart';
import 'package:quizmo/core/protocol/messages.dart';
import 'package:quizmo/presentation/cohost/cohost_launch.dart';

const question = TrueFalseQuestion(
  id: 'q',
  prompt: 'True?',
  correctAnswer: true,
  adminNotes: 'Secret note',
  timeLimit: Duration.zero,
);

void main() {
  test('registry: tokens, rights, revoking', () {
    final registry = CoHostRegistry();
    expect(registry.accepts('x'), isFalse);
    final token = registry.grant(CoHostRights.flow);
    expect(token, hasLength(32));
    expect(registry.accepts(token), isTrue);
    expect(registry.grant(CoHostRights.corrections), token);
    expect(registry.rights, CoHostRights.corrections);
    registry.revoke();
    expect(registry.accepts(token), isFalse);
  });

  test('commands round-trip and need the right rights', () {
    final commands = <CoHostCommand>[
      const NextCommand(),
      const EndRoundCommand(),
      const RevealCommand(),
      const HintCommand(back: true),
      const SlideCommand('s'),
      const SlideCommand(null),
      const BuzzerJudgeCommand(correct: true),
      const GradesCommand({'p': true}),
      const CloseBettingCommand(),
      const PointsCommand(participantId: 'a', delta: 2, requestId: 'r'),
    ];
    for (final command in commands) {
      final message = CoHostCommandMessage(command);
      expect(ClientMessage.decode(message.encode()), message);
    }
    expect(
      const PointsCommand(
        participantId: 'a',
        delta: 1,
        requestId: 'r',
      ).allowedWith(CoHostRights.flow),
      isFalse,
    );
  });

  test('co-host link keeps the session parameters', () {
    final link = coHostLinkFor(
      Uri.parse('https://relay.example/join?session=abc&quizmo_key=k'),
      'tok',
    );
    expect(coHostTokenOf(link), 'tok');
    expect(link.queryParameters['session'], 'abc');
    expect(link.queryParameters['quizmo_key'], 'k');
    expect(coHostTokenOf(Uri.parse('https://x/?view=tv')), isNull);
  });

  test('a co-host gets host data and runs the game; players never', () async {
    final engine = QuizEngineBloc(questionBank: const [question]);
    final server = EmbeddedServer(engine: engine);
    final endpoint = await server.start(port: 0);
    final player = QuizClient(baseUri: endpoint.loopbackUri);
    final remote = QuizClient(baseUri: endpoint.loopbackUri);
    final intruder = QuizClient(baseUri: endpoint.loopbackUri);
    try {
      engine.add(const StartGameEvent());
      await player.connect(name: 'Player', handshakeProbes: 1);
      await expectLater(intruder.coHost(token: 'wrong'), throwsA(anything));
      final token = engine.coHosts.grant(CoHostRights.flow);
      final firstSnapshot = remote.coHostSnapshots.first;
      await remote.coHost(token: token);
      expect(remote.coHostRights, CoHostRights.flow);
      expect(
        (await firstSnapshot).game.questionBank.single.adminNotes,
        'Secret note',
      );
      expect(engine.coHosts.devices, hasLength(1));

      final started = remote.coHostSnapshots.firstWhere(
        (m) => m.game.round.question?.id == 'q',
      );
      final playerSees = player.games.firstWhere(
        (g) => g.round.question?.id == 'q',
      );
      remote.sendCoHost(const NextCommand());
      final hostView = await started;
      expect(hostView.game.round.question!.hasSolution, isTrue);
      final guest = await playerSees;
      expect(guest.round.question!.hasSolution, isFalse);
      expect(guest.questionBank, isEmpty);

      final revealed = remote.coHostSnapshots.firstWhere(
        (m) => m.game.round.status == RoundStatus.revealed,
      );
      remote.sendCoHost(const EndRoundCommand());
      await revealed;

      // Without the corrections right points stay untouched.
      remote.sendCoHost(
        const PointsCommand(participantId: 'x', delta: 5, requestId: 'r1'),
      );
      final refused = await remote.errors.firstWhere(
        (error) => error.code == 'coHostRights',
      );
      expect(refused.code, 'coHostRights');

      final revoked = remote.errors.firstWhere(
        (error) => error.code == 'coHostRevoked',
      );
      engine.coHosts.revoke();
      await revoked;
    } finally {
      await player.dispose();
      await remote.dispose();
      await intruder.dispose();
      await server.stop();
      await engine.close();
    }
  });
}
