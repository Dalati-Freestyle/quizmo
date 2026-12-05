/// Version history, trash and undo in the editor (#108).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/quiz_history.dart';
import 'package:quizmo/core/data/quiz_repository.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/quizmaster/editor/quiz_editor_cubit.dart';
import 'package:quizmo/presentation/quizmaster/editor/quiz_library_cubit.dart';

const picture = ImageAttachment(
  asset: MediaAsset(
    id: '6eac1db9594fa41f49be880b8dd3fa9d0a2c81361a6b2ee54896688adfb9fbbf',
    mimeType: 'image/svg+xml',
    data: 'PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciIHZpZXdCb3g9IjAgMCAxMjAgODAiPjxyZWN0IHdpZHRoPSIxMjAiIGhlaWdodD0iODAiIGZpbGw9IiMxZTg4ZTUiLz48Y2lyY2xlIGN4PSI2MCIgY3k9IjQwIiByPSIyNCIgZmlsbD0iI2ZmZWIzYiIvPjwvc3ZnPg==',
  ),
);

Quiz quiz({List<Question>? questions, String name = 'Quiz'}) => Quiz(
  id: 'quiz',
  name: name,
  description: 'd',
  category: 'c',
  questions:
      questions ??
      const [
        TrueFalseQuestion(
          id: 'q1',
          prompt: 'One',
          correctAnswer: true,
          media: [picture],
        ),
      ],
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

void main() {
  test('versions record what changed and share media bytes', () {
    var history = const QuizHistory().withVersion(quiz(), DateTime.utc(2026));
    // Saving the same content again adds nothing.
    history = history.withVersion(quiz(), DateTime.utc(2026, 1, 2));
    expect(history.versionsOf('quiz'), hasLength(1));
    final changed = quiz(
      questions: const [
        TrueFalseQuestion(
          id: 'q1',
          prompt: 'One!',
          correctAnswer: true,
          media: [picture],
        ),
        TrueFalseQuestion(id: 'q2', prompt: 'Two', correctAnswer: false),
      ],
    );
    history = history.withVersion(changed, DateTime.utc(2026, 1, 3));
    final last = history.versionsOf('quiz').last;
    expect(last.changes.changed, ['One!']);
    expect(last.changes.added, ['Two']);
    // One copy of the picture for both versions.
    expect(history.media, hasLength(1));
    expect(history.encode().split(picture.asset.data!).length - 1, 1);
    // Restoring brings the bytes back.
    final restored = QuizHistory.decode(history.encode())
        .restoreVersion(history.versionsOf('quiz').first);
    expect(restored.questions.single, quiz().questions.single);
  });

  test('at most 20 versions are kept', () {
    var history = const QuizHistory();
    for (var i = 0; i < 25; i++) {
      history = history.withVersion(quiz(name: 'Quiz $i'), DateTime.utc(2026));
    }
    expect(history.versionsOf('quiz'), hasLength(QuizHistory.maxVersions));
    expect(history.versionsOf('quiz').last.changes.settings, isTrue);
  });

  test('deleted quizzes go to the trash and come back', () async {
    final repository = InMemoryQuizRepository();
    final cubit = QuizLibraryCubit(
      repository: repository,
      history: QuizHistoryRepository.memory(),
    );
    addTearDown(cubit.close);
    await repository.save(quiz());
    await repository.save(quiz().copyWith(id: 'other', name: 'Other'));
    await cubit.load();
    await cubit.delete(quiz());
    expect((await repository.loadAll()).map((q) => q.id), ['other']);
    final trash = (await cubit.history.load()).trash;
    expect(trash.single.name, 'Quiz');
    await cubit.restoreTrashed(trash.single);
    expect((await repository.loadAll()).map((q) => q.id), contains('quiz'));
    expect((await cubit.history.load()).trash, isEmpty);
    await cubit.delete(quiz());
    await cubit.purgeTrash();
    expect((await cubit.history.load()).trash, isEmpty);
  });

  test('undo and redo in the editor, typing is one step', () async {
    var now = DateTime.utc(2026);
    final history = QuizHistoryRepository.memory();
    final cubit = QuizEditorCubit(
      repository: InMemoryQuizRepository(),
      quiz: quiz(),
      now: () => now,
      history: history,
    );
    addTearDown(cubit.close);
    for (final name in ['Q', 'Qu', 'Qui']) {
      now = now.add(const Duration(milliseconds: 200));
      cubit.updateMetadata(name: name, description: 'd', category: 'c');
    }
    expect(cubit.state.canUndo, isTrue);
    cubit.undo();
    expect(cubit.state.draft.name, 'Quiz');
    expect(cubit.state.canRedo, isTrue);
    cubit.redo();
    expect(cubit.state.draft.name, 'Qui');
    now = now.add(const Duration(seconds: 5));
    await cubit.save();
    expect((await history.load()).versionsOf('quiz'), hasLength(1));
  });
}
