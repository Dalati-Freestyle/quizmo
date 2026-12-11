/// Editing a quiz together (#93): locks per question, conflicts shown,
/// nothing lost on a reconnect, over the real LAN server.
library;

import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/backend/collab/collab_server_io.dart';
import 'package:quizmo/core/collab/collab_client.dart';
import 'package:quizmo/core/collab/collab_hub.dart';
import 'package:quizmo/core/collab/collab_ops.dart';
import 'package:quizmo/core/collab/collab_session.dart';
import 'package:quizmo/core/models/models.dart';

Quiz quiz() => Quiz(
  id: 'quiz',
  name: 'Gemeinsam',
  description: 'd',
  category: 'c',
  questions: const [
    TrueFalseQuestion(id: 'q1', prompt: 'One', correctAnswer: true),
    TrueFalseQuestion(id: 'q2', prompt: 'Two', correctAnswer: false),
  ],
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

TrueFalseQuestion renamed(String id, String prompt) =>
    TrueFalseQuestion(id: id, prompt: prompt, correctAnswer: true);

void main() {
  test('diff and apply: changes, inserts, order and settings', () {
    final before = quiz();
    final after = before.copyWith(
      name: 'Neu',
      questions: [
        const TrueFalseQuestion(id: 'q3', prompt: 'Three', correctAnswer: true),
        before.questions[1],
        renamed('q1', 'Eins'),
      ],
    );
    var result = before;
    for (final op in diffQuiz(before, after)) {
      result = applyOp(result, op).quiz!;
    }
    expect(result.name, 'Neu');
    expect(result.questions.map((q) => q.id), ['q3', 'q2', 'q1']);
    expect(result.questions.last.prompt, 'Eins');
  });

  test('a locked question is refused for the others', () {
    final session = CollabSession(quiz(), ownerName: 'Lena');
    session.join('a', 'Anna');
    session.join('b', 'Ben');
    expect(session.lock('a', 'q1'), isNull);
    expect(session.lock('b', 'q1'), 'Anna');
    expect(
      session.apply('b', 'op1', ReplaceQuestionOp(renamed('q1', 'x'))),
      contains('Anna'),
    );
    expect(
      session.apply('a', 'op2', ReplaceQuestionOp(renamed('q1', 'Eins'))),
      isNull,
    );
    expect(session.quiz.questions.first.prompt, 'Eins');
    session.unlock('a', 'q1');
    expect(session.lock('b', 'q1'), isNull);
  });

  test('concurrent settings changes are refused, never overwritten', () {
    final session = CollabSession(quiz(), ownerName: 'Lena');
    final base = quiz();
    final first = diffQuiz(base, base.copyWith(name: 'A')).single;
    final second = diffQuiz(base, base.copyWith(name: 'B')).single;
    expect(session.apply('a', 'o1', first), isNull);
    expect(session.apply('b', 'o2', second), isNotNull);
    expect(session.quiz.name, 'A');
  });

  test('a resent change is applied once; locks wait for a reconnect', () {
    var now = DateTime.utc(2026);
    final session = CollabSession(quiz(), ownerName: 'Lena', now: () => now);
    session.join('a', 'Anna');
    const insert = InsertQuestionOp(
      2,
      TrueFalseQuestion(id: 'q3', prompt: 'Drei', correctAnswer: true),
    );
    expect(session.apply('a', 'x1', insert), isNull);
    expect(session.apply('a', 'x1', insert), isNull);
    expect(session.quiz.questions, hasLength(3));
    session.lock('a', 'q1');
    session.leave('a');
    now = now.add(const Duration(minutes: 1));
    session.expireLocks();
    expect(session.locks, contains('q1'));
    now = now.add(const Duration(minutes: 2));
    session.expireLocks();
    expect(session.locks, isEmpty);
  });

  test('two editors over the LAN server, media upload and reconnect', () async {
    final session = CollabSession(quiz(), ownerName: 'Lena');
    final hub = CollabHub(session: session, token: 'secret-token');
    final server = createCollabTransport(hub);
    final bases = await server.start();
    final base = bases.first.replace(host: '127.0.0.1');
    final anna = CollabClient(
      baseUri: base,
      token: 'secret-token',
      name: 'Anna',
    );
    final intruder = CollabClient(baseUri: base, token: 'wrong', name: 'X');
    try {
      final firstState = anna.states.first;
      await anna.connect();
      final state = await firstState;
      expect(state.quiz.questions, hasLength(2));
      expect(
        state.participants.map((p) => p.name),
        containsAll(['Lena', 'Anna']),
      );

      final denied = intruder.statuses.firstWhere(
        (s) => s == CollabConnection.denied,
      );
      await intruder.connect();
      await denied;

      session.lock(collabOwnerId, 'q2');
      expect(await anna.lock('q2'), 'Lena');
      expect(await anna.lock('q1'), isNull);

      final bytes = utf8.encode('<svg xmlns="http://www.w3.org/2000/svg"/>');
      final asset = MediaAsset(
        id: sha256.convert(bytes).toString(),
        mimeType: 'image/svg+xml',
        data: base64Encode(bytes),
      );
      final changed = session.changes.first;
      await anna.send(
        ReplaceQuestionOp(
          TrueFalseQuestion(
            id: 'q1',
            prompt: 'Eins',
            correctAnswer: true,
            media: [ImageAttachment(asset: asset)],
          ),
        ),
      );
      final change = await changed;
      expect(change.byClient, startsWith('c:'));
      expect(change.quiz.questions.first.media.single.asset!.data, asset.data);
      expect(hub.media(asset.id, 0, 1 << 20)?.bytes, bytes);

      await anna.close();
      final reconnected = anna.statuses.firstWhere(
        (s) => s == CollabConnection.connected,
      );
      unawaited(anna.connect());
      await reconnected;
      final added = session.changes.firstWhere(
        (c) => c.quiz.questions.length == 3,
      );
      await anna.send(
        const InsertQuestionOp(
          2,
          TrueFalseQuestion(id: 'q3', prompt: 'Drei', correctAnswer: true),
        ),
      );
      await added;

      final ended = anna.statuses.firstWhere(
        (s) => s == CollabConnection.ended,
      );
      await server.stop();
      await ended;
    } finally {
      await anna.dispose();
      await intruder.dispose();
      await session.close();
    }
  });
}
