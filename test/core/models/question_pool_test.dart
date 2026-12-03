import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/models.dart';

import '../simulation/bot_decisions_test.dart' show simulationQuestions;

final _now = DateTime.utc(2026, 12, 1);

String Function() _newIds() {
  var next = 0;
  return () => next++ == 0 ? 'q-new' : 'q-new-$next';
}

String Function() _ids() {
  var next = 0;
  return () => 'pool-${next++}';
}

final _image = ImageAttachment(
  asset: MediaAsset.upload(
    Uint8List.fromList(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
      ),
    ),
    'png',
  ),
);

void main() {
  test('every question kind survives the pool losslessly, media included', () {
    final questions = [
      for (final question in simulationQuestions)
        Question.fromJson({
          ...question.toJson(),
          'media': [_image.toJson()],
        }),
    ];
    final pool = const QuestionPool().addAll(
      questions,
      createId: _ids(),
      now: _now,
      tags: const ['Geo'],
      difficulty: PoolDifficulty.hard,
      source: 'Quiz',
    );
    final restored = QuestionPool.decode(pool.encode());
    expect(restored, pool);
    for (final (index, entry) in restored.entries.indexed) {
      expect(entry.question.runtimeType, questions[index].runtimeType);
      expect({
        ...entry.question.toJson(),
        'id': questions[index].id,
      }, questions[index].toJson());
      expect(entry.question.media.single, _image);
    }
  });

  test('search and filters combine; empty results stay empty', () {
    final ids = _ids();
    var pool = const QuestionPool().addAll(
      const [
        TrueFalseQuestion(
          id: 'a',
          prompt: 'Ist **Paris** groß?',
          correctAnswer: true,
        ),
        ShortAnswerQuestion(
          id: 'b',
          prompt: 'Hauptstadt?',
          acceptedAnswers: ['Berlin'],
        ),
      ],
      createId: ids,
      now: _now,
      tags: const ['Geografie'],
      difficulty: PoolDifficulty.easy,
    );
    pool = pool.addAll(
      const [BuzzerQuestion(id: 'c', prompt: 'Wer singt?')],
      createId: ids,
      now: _now,
      tags: const ['Musik'],
    );
    expect(pool.tags, ['Geografie', 'Musik']);
    expect(pool.search(const PoolFilter(text: 'paris')).single.id, 'pool-0');
    expect(pool.search(const PoolFilter(text: 'berlin')).single.id, 'pool-1');
    expect(pool.search(const PoolFilter(tags: {'geografie'})), hasLength(2));
    expect(
      pool.search(
        const PoolFilter(
          tags: {'Geografie'},
          kinds: {'Freitext'},
          difficulties: {PoolDifficulty.easy},
        ),
      ),
      hasLength(1),
    );
    expect(
      pool.search(const PoolFilter(text: 'paris', tags: {'Musik'})),
      isEmpty,
    );
    expect(
      pool.search(const PoolFilter(difficulties: {PoolDifficulty.hard})),
      isEmpty,
    );
    expect(pool.search(const PoolFilter()), hasLength(3));
  });

  test('copies into a quiz are independent and get new ids on collision', () {
    final pool = const QuestionPool().addAll(
      const [TrueFalseQuestion(id: 'x', prompt: 'P', correctAnswer: true)],
      createId: _ids(),
      now: _now,
    );
    final entry = pool.entries.single;
    final copies = QuestionPool.copiesForQuiz(
      [entry, entry],
      {'pool-0'},
      createId: _newIds(),
    );
    expect(copies.first.id, 'q-new');
    expect(copies.last.id, isNot('q-new'));
    expect(copies.map((q) => q.id).toSet(), hasLength(2));
    // Changing the pool afterwards does not touch the copies.
    final edited = pool.replace(
      entry.copyWith(
        question: const TrueFalseQuestion(id: 'pool-0', prompt: 'Neu'),
      ),
    );
    expect(copies.first.prompt, 'P');
    expect(edited.entries.single.question.prompt, 'Neu');
    expect(pool.remove({'pool-0'}).entries, isEmpty);
    expect(copies.first.prompt, 'P');
  });

  test('duplicating and merging never overwrite an entry', () {
    final ids = _ids();
    final pool = const QuestionPool().addAll(
      const [TrueFalseQuestion(id: 'x', prompt: 'P')],
      createId: ids,
      now: _now,
    );
    final twice = pool.duplicate('pool-0', createId: ids, now: _now);
    expect(twice.entries.map((e) => e.id), ['pool-0', 'pool-1']);
    final merged = twice.merge(twice, createId: ids);
    expect(merged.entries, hasLength(4));
    expect(merged.entries.map((e) => e.id).toSet(), hasLength(4));
  });

  test('older schemas go through the importers, newer ones ask to update', () {
    final current = const QuestionPool().addAll(
      const [
        ShortAnswerQuestion(id: 'x', prompt: 'P', acceptedAnswers: ['A']),
      ],
      createId: _ids(),
      now: _now,
    );
    final json = current.toJson();
    final older = jsonEncode({...json, 'schemaVersion': 18});
    expect(QuestionPool.decode(older).entries.single.question.prompt, 'P');
    final newer = jsonEncode({...json, 'schemaVersion': 999});
    expect(
      () => QuestionPool.decode(newer),
      throwsA(
        isA<QuestionPoolException>().having(
          (e) => e.requiredSchemaVersion,
          'required',
          999,
        ),
      ),
    );
    expect(
      () => QuestionPool.decode('{"format":"quizmo-question-pool"}'),
      throwsA(isA<QuestionPoolException>()),
    );
    expect(
      () => QuestionPool.decode('{"schemaVersion":19}'),
      throwsA(isA<QuestionPoolException>()),
    );
  });

  group('random quiz', () {
    QuestionPool pool() {
      var next = 0;
      String id() => 'pool-${next++}';
      QuestionPool add(
        QuestionPool pool,
        String tag,
        int n, {
        bool solution = true,
      }) => pool.addAll(
        [
          for (var i = 0; i < n; i++)
            solution
                ? TrueFalseQuestion(
                    id: 'q',
                    prompt: '$tag $i',
                    correctAnswer: true,
                  )
                : MultipleChoiceQuestion(
                    id: 'q',
                    prompt: '$tag $i',
                    options: const [
                      AnswerOption(id: 'a', label: 'A'),
                      AnswerOption(id: 'b', label: 'B'),
                    ],
                  ),
        ],
        createId: id,
        now: _now,
        tags: [tag],
      );
      return add(
        add(add(const QuestionPool(), 'Geo', 4), 'Musik', 2),
        'Ohne',
        3,
        solution: false,
      );
    }

    test('draws the topic distribution and fills up, never twice', () {
      final selection = pool().draw(
        const RandomQuizPlan(count: 5, perTag: {'geo': 2, 'Musik': 2}),
        Random(1),
      );
      expect(selection.shortfalls, isEmpty);
      expect(selection.entries, hasLength(5));
      expect(selection.entries.map((e) => e.id).toSet(), hasLength(5));
      expect(
        selection.entries.where((e) => e.tags.contains('Musik')),
        hasLength(2),
      );
      // Questions without solution do not fit a standard quiz.
      expect(selection.entries.where((e) => e.tags.contains('Ohne')), isEmpty);
    });

    test('a too small pool is reported instead of repeating', () {
      final selection = pool().draw(
        const RandomQuizPlan(count: 10, perTag: {'Musik': 3}),
        Random(2),
      );
      expect(selection.entries, hasLength(6));
      expect(selection.shortfalls, [
        const RandomShortfall(tag: 'Musik', wanted: 3, available: 2),
        const RandomShortfall(wanted: 10, available: 6),
      ]);
    });

    test('used questions can be left out', () {
      final used = pool().markUsed(['pool-0', 'pool-1']);
      expect(used['pool-0']!.timesUsed, 1);
      expect(QuestionPool.decode(used.encode()), used);
      final selection = used.draw(
        const RandomQuizPlan(count: 6, onlyUnused: true),
        Random(3),
      );
      expect(selection.entries.map((e) => e.id), isNot(contains('pool-0')));
      expect(selection.entries, hasLength(4));
      expect(selection.shortfalls.single.available, 4);
    });

    test('filters apply to the draw', () {
      final selection = pool().draw(
        const RandomQuizPlan(count: 3, filter: PoolFilter(tags: {'Geo'})),
        Random(4),
      );
      expect(selection.entries.every((e) => e.tags.contains('Geo')), isTrue);
    });
  });

  group('sync with the quizzes', () {
    Quiz quiz(String id, List<Question> questions) => Quiz(
      id: id,
      name: 'Quiz $id',
      description: 'd',
      category: 'c',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
      questions: questions,
    );
    const a = TrueFalseQuestion(id: 'q1', prompt: 'A?', correctAnswer: true);
    const b = TrueFalseQuestion(id: 'q2', prompt: 'B?', correctAnswer: false);

    test('every quiz question lands in the pool once', () {
      final ids = _ids();
      final first = const QuestionPool().syncFrom(
        [
          quiz('x', const [a, b]),
          quiz('y', const [a]),
        ],
        createId: ids,
        now: _now,
      );
      // The same question in two quizzes is kept once.
      expect(first.added, 2);
      expect(first.pool.entries.first.source, 'Quiz x');
      expect(first.pool.entries.first.origin, 'x/q1');
      final again = first.pool.syncFrom(
        [
          quiz('x', const [a, b]),
        ],
        createId: ids,
        now: _now,
      );
      expect(again.added + again.updated, 0);
      expect(QuestionPool.decode(first.pool.encode()), first.pool);
    });

    test(
      'a changed quiz question updates its copy unless edited in the pool',
      () {
        final ids = _ids();
        final pool = const QuestionPool()
            .syncFrom(
              [
                quiz('x', const [a, b]),
              ],
              createId: ids,
              now: _now,
            )
            .pool;
        const changed = TrueFalseQuestion(id: 'q1', prompt: 'A neu?');
        final synced = pool.syncFrom(
          [
            quiz('x', const [changed, b]),
          ],
          createId: ids,
          now: _now,
        );
        expect(synced.updated, 1);
        expect(synced.pool.entries.first.question.prompt, 'A neu?');
        expect(synced.pool.entries.first.id, pool.entries.first.id);
        final edited = synced.pool.replace(
          synced.pool.entries.first.copyWith(editedInPool: true),
        );
        final kept = edited.syncFrom(
          [
            quiz('x', const [a, b]),
          ],
          createId: ids,
          now: _now,
        );
        expect(kept.updated, 0);
        expect(kept.pool.entries.first.question.prompt, 'A neu?');
      },
    );

    test('questions taken from the pool are not added again', () {
      final ids = _ids();
      final pool = const QuestionPool().addAll([a], createId: ids, now: _now);
      final copies = QuestionPool.copiesForQuiz(
        pool.entries,
        const {},
        createId: ids,
      );
      final synced = pool.syncFrom(
        [quiz('r', copies)],
        createId: ids,
        now: _now,
      );
      expect(synced.added, 0);
    });
  });

  test('gaps can be filtered and completed in bulk', () {
    final ids = _ids();
    var pool = const QuestionPool().addAll(
      const [
        TrueFalseQuestion(id: 'a', prompt: 'A'),
        TrueFalseQuestion(id: 'b', prompt: 'B', category: 'Geo'),
      ],
      createId: ids,
      now: _now,
    );
    expect(
      pool.search(const PoolFilter(missing: {PoolGap.tags})),
      hasLength(2),
    );
    expect(
      pool.search(const PoolFilter(missing: {PoolGap.category})).single.id,
      'pool-0',
    );
    expect(pool.categories, ['Geo']);
    pool = pool.completeMetadata(
      {'pool-0', 'pool-1'},
      addTags: const ['Welt'],
      difficulty: PoolDifficulty.easy,
      category: 'Geo',
    );
    expect(
      pool.search(
        const PoolFilter(
          missing: {PoolGap.tags, PoolGap.difficulty, PoolGap.category},
        ),
      ),
      isEmpty,
    );
    expect(pool.entries.every((e) => e.tags.single == 'Welt'), isTrue);
    expect(pool.entries.first.editedInPool, isTrue);
  });
}
