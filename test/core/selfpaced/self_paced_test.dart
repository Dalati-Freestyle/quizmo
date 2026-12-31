import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/selfpaced/self_paced.dart';

Quiz _quiz() => Quiz(
  id: 'quiz',
  name: 'Alone',
  description: 'd',
  category: 'c',
  questions: const [
    MultipleChoiceQuestion(
      id: 'q1',
      prompt: 'Two plus two?',
      options: [
        AnswerOption(id: 'a', label: '3'),
        AnswerOption(id: 'b', label: '4'),
      ],
      correctOptionId: 'b',
    ),
    BuzzerQuestion(id: 'buzz', prompt: 'Buzz'),
    TrueFalseQuestion(id: 'q2', prompt: 'Sky blue?', correctAnswer: true),
  ],
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

AnswerSubmission _mc(String option) => MultipleChoiceAnswer(
  playerId: 'x',
  questionId: 'q1',
  clientTimestampMicros: 0,
  clockOffsetMicros: 0,
  optionId: option,
);

void main() {
  final start = DateTime.utc(2026, 12, 1, 12);
  late SelfPacedRun run;
  setUp(() {
    run = SelfPacedRun.publish(
      _quiz(),
      start.add(const Duration(days: 1)),
      start,
    ).$1;
  });

  test('a Chris takes part as Christoph (#129)', () {
    final joined = run.join('chris', 'device-1', start);
    expect(run.participants[joined.id]!.name, 'Christoph');
    expect(run.join('Christoph', 'device-2', start).error, 'taken');
  });

  test('only questions without a host are played', () {
    expect(run.questions.map((q) => q.id), ['q1', 'q2']);
  });

  test('a participant answers question by question, solutions hidden', () {
    final joined = run.join('Ben', 'device-1', start);
    final p = run.participant(joined.id!, joined.token!)!;
    final step = run.current(p, start) as SelfPacedQuestion;
    expect(step.number, 1);
    expect(step.count, 2);
    expect((step.question as MultipleChoiceQuestion).correctOptionId, isNull);
    expect(
      run.answer(p, _mc('b'), start.add(const Duration(seconds: 5))),
      isNull,
    );
    expect(p.points, greaterThan(0));
    final second = run.current(p, start.add(const Duration(seconds: 6)));
    expect((second as SelfPacedQuestion).question.id, 'q2');
  });

  test('time up costs the question, late answers are refused', () {
    final joined = run.join('Ben', 'device-1', start);
    final p = run.participant(joined.id!, joined.token!)!;
    run.current(p, start);
    final late = start.add(const Duration(seconds: 40));
    expect(run.answer(p, _mc('b'), late), isNotNull);
    expect(p.answers.single.points, 0);
    expect(p.index, 1);
  });

  test('one participation per device and per name', () {
    final first = run.join('Ben', 'device-1', start);
    final again = run.join('Other', 'device-1', start);
    expect(again.id, first.id);
    expect(run.participant(first.id!, first.token!), isNull);
    expect(run.join('ben', 'device-2', start).error, 'taken');
    expect(run.join('', 'device-3', start).error, 'name');
  });

  test('results only after the deadline, media follow the progress', () {
    final joined = run.join('Ben', 'device-1', start);
    final p = run.participant(joined.id!, joined.token!)!;
    run.current(p, start);
    run.answer(p, _mc('a'), start.add(const Duration(seconds: 2)));
    expect(run.progress()['participants'], 1);
    final end = start.add(const Duration(days: 2));
    expect(run.join('Late', 'device-9', end).error, 'over');
    final results = run.results();
    final board = results['leaderboard']! as List<Object?>;
    expect(board, hasLength(1));
    expect(run.current(p, end), isA<SelfPacedDone>());
  });

  test('a run survives a round trip through JSON', () {
    final joined = run.join('Ben', 'device-1', start);
    final p = run.participant(joined.id!, joined.token!)!;
    run.current(p, start);
    run.answer(p, _mc('b'), start.add(const Duration(seconds: 1)));
    final copy = SelfPacedRun.fromJson(run.toJson());
    expect(copy.id, run.id);
    expect(copy.participants[p.id]!.points, p.points);
    expect(copy.participant(joined.id!, joined.token!), isNotNull);
  });
}
