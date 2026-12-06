/// Editing together through the internet relay (#93), as from the browser.
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/backend/collab/collab_server_web.dart';
import 'package:quizmo/backend/internet_server.dart';
import 'package:quizmo/backend/web_client_bundle.dart';
import 'package:quizmo/core/collab/collab_client.dart';
import 'package:quizmo/core/collab/collab_hub.dart';
import 'package:quizmo/core/collab/collab_ops.dart';
import 'package:quizmo/core/collab/collab_session.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:web_socket_channel/io.dart';

void main() {
  test('a relay room carries the shared editing session', () async {
    const origin = 'https://quiz.example.com';
    final server = InternetServer(
      publicOrigin: Uri.parse(origin),
      webClient: InMemoryWebClientBundle({
        'index.html': Uint8List.fromList(utf8.encode('<html>quizmo</html>')),
      }),
    );
    final port = await server.start(port: 0);
    final base = Uri.parse('http://127.0.0.1:$port');
    final session = CollabSession(
      Quiz(
        id: 'quiz',
        name: 'Relay',
        description: 'd',
        category: 'c',
        questions: const [
          TrueFalseQuestion(id: 'q1', prompt: 'One', correctAnswer: true),
        ],
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      ),
      ownerName: 'Lena',
    );
    final hub = CollabHub(session: session, token: 'relay-token');
    final relay = CollabRelay(
      hub,
      base,
      connect: (uri) =>
          IOWebSocketChannel.connect(uri, headers: {'Origin': origin}),
    );
    final room = (await relay.start()).single;
    expect(room.path, startsWith('/rooms/'));
    final ben = CollabClient(baseUri: room, token: 'relay-token', name: 'Ben');
    try {
      final first = ben.states.first;
      await ben.connect();
      expect((await first).quiz.name, 'Relay');
      final changed = session.changes.first;
      await ben.send(
        const ReplaceQuestionOp(
          TrueFalseQuestion(id: 'q1', prompt: 'Eins', correctAnswer: true),
        ),
      );
      expect((await changed).quiz.questions.single.prompt, 'Eins');
    } finally {
      await ben.dispose();
      await relay.stop();
      await session.close();
      await server.close();
    }
  });
}
