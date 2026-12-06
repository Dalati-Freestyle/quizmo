/// Self-paced play (#113) through the internet server, as from the app.
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:quizmo/backend/internet_server.dart';
import 'package:quizmo/backend/self_paced_host.dart';
import 'package:quizmo/backend/web_client_bundle.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/self_paced_client.dart';
import 'package:web_socket_channel/io.dart';

void main() {
  test('publish, play and read the results of a self-paced run', () async {
    const origin = 'https://quiz.example.com';
    var now = DateTime.now().toUtc();
    final directory = await Directory.systemTemp.createTemp('selfpaced');
    final host = SelfPacedHost(directory: directory, now: () => now);
    final server = InternetServer(
      publicOrigin: Uri.parse(origin),
      selfPaced: host,
      webClient: InMemoryWebClientBundle({
        'index.html': Uint8List.fromList(utf8.encode('<html>quizmo</html>')),
      }),
    );
    final port = await server.start(port: 0);
    final base = Uri.parse('http://127.0.0.1:$port');
    final picture = MediaAsset.upload(
      Uint8List.fromList(utf8.encode('<svg>picture</svg>')),
      'svg',
    );
    final quiz = Quiz(
      id: 'quiz',
      name: 'Alone',
      description: 'd',
      category: 'c',
      questions: [
        TrueFalseQuestion(
          id: 'q1',
          prompt: 'One',
          correctAnswer: true,
          media: [ImageAttachment(asset: picture)],
        ),
        const TrueFalseQuestion(id: 'q2', prompt: 'Two', correctAnswer: false),
      ],
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );
    final client = SelfPacedClient(
      origin: base,
      connect: (uri) =>
          IOWebSocketChannel.connect(uri, headers: {'Origin': origin}),
    );
    try {
      final run = await client.publish(quiz, now.add(const Duration(hours: 1)));
      expect(run.questions, 2);
      expect(selfPacedRunOf(run.link), run.id);

      final info = await client.info(run.id);
      expect(info.title, 'Alone');
      expect(info.over, isFalse);
      await expectLater(
        client.results(run.id),
        throwsA(isA<SelfPacedException>()),
      );
      final progress = await client.results(run.id, ownerKey: run.ownerKey);
      expect(progress.isProgress, isTrue);

      // Media stay hidden without a participation.
      final hidden = await http.get(
        base.replace(path: '/rooms/sp-${run.id}/api/media/${picture.id}'),
      );
      expect(hidden.statusCode, 403);

      final me = await client.join(run.id, name: 'Ben', device: 'dev-1');
      final first = await client.current(
        run.id,
        participantId: me.participantId,
        token: me.token,
      );
      expect(first, isA<SelfPacedTurnQuestion>());
      final question = (first as SelfPacedTurnQuestion).question;
      expect((question as TrueFalseQuestion).correctAnswer, isNull);

      final mediaUri = client.mediaBase(
        run.id,
        participantId: me.participantId,
        token: me.token,
      );
      final media = await http.get(
        mediaUri.replace(path: '${mediaUri.path}/api/media/${picture.id}'),
      );
      expect(media.statusCode, 206);
      expect(utf8.decode(media.bodyBytes), '<svg>picture</svg>');

      await client.answer(
        run.id,
        participantId: me.participantId,
        token: me.token,
        answer: const TrueFalseAnswer(
          playerId: 'p',
          questionId: 'q1',
          clientTimestampMicros: 0,
          clockOffsetMicros: 0,
          value: true,
        ),
      );
      final second = await client.current(
        run.id,
        participantId: me.participantId,
        token: me.token,
      );
      expect((second as SelfPacedTurnQuestion).number, 2);
      await client.answer(
        run.id,
        participantId: me.participantId,
        token: me.token,
        answer: const TrueFalseAnswer(
          playerId: 'p',
          questionId: 'q2',
          clientTimestampMicros: 0,
          clockOffsetMicros: 0,
          value: true,
        ),
      );
      final done = await client.current(
        run.id,
        participantId: me.participantId,
        token: me.token,
      );
      expect(done, isA<SelfPacedTurnDone>());

      now = now.add(const Duration(hours: 2));
      final results = await client.results(run.id);
      expect(results.leaderboard.single.name, 'Ben');
      expect(results.leaderboard.single.correct, 1);
      expect(results.questions, hasLength(2));
      expect(
        (results.questions.first.question as TrueFalseQuestion).correctAnswer,
        isTrue,
      );

      // Saved runs come back after a restart.
      await host.flush();
      final restarted = SelfPacedHost(directory: directory, now: () => now);
      await restarted.load();
      expect(
        directory.listSync().whereType<File>().where(
          (f) => f.path.endsWith('.selfpaced.json'),
        ),
        hasLength(1),
      );
    } finally {
      client.close();
      await server.close();
      await directory.delete(recursive: true);
    }
  });

  test('publishing needs the server origin', () async {
    final server = InternetServer(
      publicOrigin: Uri.parse('https://quiz.example.com'),
      selfPaced: SelfPacedHost(),
      webClient: InMemoryWebClientBundle({
        'index.html': Uint8List.fromList(utf8.encode('<html>quizmo</html>')),
      }),
    );
    final port = await server.start(port: 0);
    final client = SelfPacedClient(
      origin: Uri.parse('http://127.0.0.1:$port'),
      connect: (uri) => IOWebSocketChannel.connect(
        uri,
        headers: {'Origin': 'https://evil.example.com'},
      ),
    );
    try {
      await expectLater(
        client.publish(
          Quiz(
            id: 'quiz',
            name: 'x',
            description: 'd',
            category: 'c',
            questions: const [
              TrueFalseQuestion(id: 'q1', prompt: 'One', correctAnswer: true),
            ],
            createdAt: DateTime.utc(2026),
            updatedAt: DateTime.utc(2026),
          ),
          DateTime.now().add(const Duration(hours: 1)),
        ),
        throwsA(anything),
      );
    } finally {
      client.close();
      await server.close();
    }
  });
}
