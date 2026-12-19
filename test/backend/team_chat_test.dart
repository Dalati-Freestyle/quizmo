/// The team chat (#189) over real sockets: only the own team receives it.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/backend/handlers/socket_handlers.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/quiz_client.dart';
import 'package:quizmo/core/sync/clock.dart';

void main() {
  late QuizEngineBloc engine;
  late SocketHub hub;
  late HttpServer server;
  final clients = <QuizClient>[];
  final received = <String, List<String>>{};
  final logs = <String>[];

  /// What reached anybody outside the team channel.
  final everybody = <String>[];

  Future<void> until(bool Function() condition) async {
    for (var i = 0; i < 200 && !condition(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(condition(), isTrue);
  }

  Future<QuizClient> join(String name, {String? team}) async {
    final uri = Uri.parse('http://127.0.0.1:${server.port}');
    final client = QuizClient(
      baseUri: uri,
      resyncInterval: const Duration(hours: 1),
    );
    clients.add(client);
    final frames = received[name] = [];
    client.teamChat.listen(
      (entries) => frames.add(entries.map((entry) => entry.text).join('|')),
    );
    client.chat.listen(
      (entries) => everybody.addAll(entries.map((entry) => entry.text)),
    );
    client.snapshots.listen((message) => everybody.add(message.encode()));
    client.socialRefusals.listen((code) => frames.add('refused $code'));
    if (team == null) {
      await client.watch();
    } else {
      await client.connect(name: name, teamId: team, handshakeProbes: 1);
    }
    return client;
  }

  Future<void> start() async {
    engine = QuizEngineBloc(
      questionBank: const [
        OrderingQuestion(
          id: 'q',
          prompt: 'Order?',
          items: [
            AnswerOption(id: 'x', label: 'X'),
            AnswerOption(id: 'y', label: 'Y'),
          ],
          correctOrder: ['x', 'y'],
          timeLimit: Duration.zero,
        ),
      ],
      teams: const {
        'a': Team(id: 'a', name: 'A'),
        'b': Team(id: 'b', name: 'B'),
      },
      mode: const TeamMode(),
    );
    hub = SocketHub(
      engine: engine,
      serverName: 'Test host',
      onLog: (entry) => logs.add(entry.message),
    );
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      if (WebSocketTransformer.isUpgradeRequest(request)) {
        final socket = await WebSocketTransformer.upgrade(request);
        hub.attach(
          stream: socket,
          send: socket.add,
          close: () async => socket.close(),
        );
      } else {
        final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'clientSentAtMicros': body['clientSentAtMicros'],
            'hostTimeMicros': systemNowMicros(),
          }),
        );
        await request.response.close();
      }
    });
  }

  tearDown(() async {
    for (final client in clients) {
      await client.dispose();
    }
    clients.clear();
    received.clear();
    logs.clear();
    everybody.clear();
    await hub.close();
    await server.close(force: true);
    await engine.close();
  });

  bool has(String name, String text) =>
      received[name]!.any((frame) => frame.contains(text));

  test('only the team reads it, also while a question runs', () async {
    await start();
    final ada = await join('ada', team: 'a');
    await join('linus', team: 'a');
    await join('other', team: 'b');
    await join('tv');
    engine.add(const SetChatSettingsEvent(onTv: true));
    engine.add(const StartRoundEvent('q'));
    await until(() => engine.state.game.round.status.acceptsInput);
    ada.postTeamChat('  Ich   nehme X ');
    await until(() => has('linus', 'Ich nehme X') && has('ada', 'Ich nehme X'));
    // The chat for everybody stays closed meanwhile.
    ada.postChat('an alle');
    await until(() => has('ada', 'refused chatClosed'));
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(has('other', 'Ich nehme X'), isFalse);
    expect(received['tv'], isEmpty);
    expect(everybody.join(), isNot(contains('Ich nehme X')));
    expect(logs.join(), isNot(contains('Ich nehme X')));
    expect(engine.social.chat, isEmpty);
  });

  test('a new member sees the history, who leaves nothing more', () async {
    await start();
    final ada = await join('ada', team: 'a');
    final other = await join('other', team: 'b');
    ada.postTeamChat('Plan A');
    await until(() => has('ada', 'Plan A'));
    await join('late', team: 'a');
    await until(() => has('late', 'Plan A'));
    engine.add(AssignTeamEvent(playerId: other.playerId!, teamId: 'a'));
    await until(() => has('other', 'Plan A'));
    engine.add(AssignTeamEvent(playerId: other.playerId!, teamId: 'b'));
    await until(() => received['other']!.last.isEmpty);
    received['other']!.clear();
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    ada.postTeamChat('Plan B');
    await until(() => has('late', 'Plan B'));
    expect(has('other', 'Plan B'), isFalse);
  });

  test('muted or switched off, nothing gets through', () async {
    await start();
    final ada = await join('ada', team: 'a');
    await join('linus', team: 'a');
    ada.postTeamChat('eins');
    await until(() => has('linus', 'eins'));
    engine.add(MutePlayerEvent(ada.playerId!, muted: true));
    // Muting also removes what was written.
    await until(() => received['linus']!.last.isEmpty);
    ada.postTeamChat('zwei');
    await until(() => has('ada', 'refused chatMuted'));
    engine.add(MutePlayerEvent(ada.playerId!, muted: false));
    engine.add(const SetChatSettingsEvent(teams: false));
    await until(() => !engine.state.game.teamChat);
    ada.postTeamChat('drei');
    await until(() => has('ada', 'refused chatClosed'));
    expect(has('linus', 'zwei'), isFalse);
    expect(has('linus', 'drei'), isFalse);
  });
}
