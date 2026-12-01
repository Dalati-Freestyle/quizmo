import 'dart:convert';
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
}
