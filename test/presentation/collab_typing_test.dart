/// Typing as a collaborator (#244): the owner confirms a change at once and
/// sends the quiz with it a moment later; until then the older quiz must not
/// come back into the field.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/backend/collab/collab_server_io.dart';
import 'package:quizmo/core/collab/collab_client.dart';
import 'package:quizmo/core/collab/collab_hub.dart';
import 'package:quizmo/core/collab/collab_ops.dart';
import 'package:quizmo/core/collab/collab_session.dart';
import 'package:quizmo/core/data/quiz_repository.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/quizmaster/editor/collab_links.dart';
import 'package:quizmo/presentation/quizmaster/editor/quiz_editor_cubit.dart';

Quiz _quiz() => Quiz(
  id: 'quiz',
  name: '',
  description: '',
  category: '',
  questions: const [
    TrueFalseQuestion(id: 'q1', prompt: 'One', correctAnswer: true),
  ],
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

void main() {
  late CollabSession session;
  late CollabTransport server;
  late CollabClient anna;
  late RemoteEditorLink link;
  late Quiz start;

  setUp(() async {
    session = CollabSession(_quiz(), ownerName: 'Lena');
    server = createCollabTransport(CollabHub(session: session, token: 't'));
    final base = (await server.start()).first.replace(host: '127.0.0.1');
    anna = CollabClient(baseUri: base, token: 't', name: 'Anna');
    link = RemoteEditorLink(anna);
    final first = anna.states.first;
    await anna.connect();
    start = (await first).quiz;
  });

  tearDown(() async {
    await anna.dispose();
    await server.stop();
    await session.close();
  });

  test('a confirmed change never goes back to the quiz before it', () async {
    final names = <String>[];
    final arrived = Completer<void>();
    link.remoteDrafts.listen((quiz) {
      names.add(quiz.name);
      if (quiz.name == 'W' && !arrived.isCompleted) arrived.complete();
    });
    link.draftChanged(start, start.copyWith(name: 'W'));
    await arrived.future.timeout(const Duration(seconds: 5));
    expect(names, everyElement('W'));
  });

  test('a refused change still gives way to the quiz of the owner', () async {
    // Both start from the same quiz, the owner is faster.
    session.ownerChanged(session.quiz.copyWith(name: 'Lena'));
    final refusal = anna.refusals.first;
    final back = link.remoteDrafts.firstWhere((quiz) => quiz.name == 'Lena');
    unawaited(anna.send(diffQuiz(start, start.copyWith(name: 'Anna')).single));
    await refusal.timeout(const Duration(seconds: 5));
    await back.timeout(const Duration(seconds: 5));
    // Nothing is on its way any more: the next refusal answers with the quiz
    // that is already here.
    final again = link.remoteDrafts.firstWhere((quiz) => quiz.name == 'Lena');
    unawaited(anna.send(diffQuiz(start, start.copyWith(name: 'Ben')).single));
    await again.timeout(const Duration(seconds: 5));
  });

  for (final pause in [30, 90, 200]) {
    test('typing with $pause ms between the keys loses nothing', () async {
      final cubit = QuizEditorCubit(
        repository: InMemoryQuizRepository(),
        quiz: start,
        link: link,
      );
      addTearDown(cubit.close);
      // The page follows the draft like `_syncFields` of the editor.
      var field = '';
      cubit.stream.listen((state) => field = state.draft.name);
      const wanted = 'Das Quiz 26';
      for (final key in wanted.split('')) {
        field += key;
        cubit.updateMetadata(name: field, description: '', category: '');
        await Future<void>.delayed(Duration(milliseconds: pause));
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(field, wanted);
      expect(session.quiz.name, wanted);
    });
  }
}
