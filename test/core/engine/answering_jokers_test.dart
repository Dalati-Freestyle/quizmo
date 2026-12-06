/// Jokers of standard and Jeopardy quizzes: "Doppelte Punkte" and
/// "Antworten reduzieren" (quiz schema 20, #95).
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/quiz_import_export.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/engine/scoring_rules.dart';
import 'package:quizmo/core/models/models.dart';

const kEpoch = 1700000000000000;

const mc = MultipleChoiceQuestion(
  id: 'q',
  prompt: 'Pick b',
  options: [
    AnswerOption(id: 'a', label: 'A'),
    AnswerOption(id: 'b', label: 'B'),
    AnswerOption(id: 'c', label: 'C'),
    AnswerOption(id: 'd', label: 'D'),
  ],
  correctOptionId: 'b',
  scoringRule: FixedPointsRule(correctPoints: 10, wrongPoints: -5),
);

const tf = TrueFalseQuestion(
  id: 'tf',
  prompt: 'True?',
  correctAnswer: true,
  scoringRule: FixedPointsRule(correctPoints: 10),
);

const teams = {'a': Team(id: 'a', name: 'A'), 'b': Team(id: 'b', name: 'B')};

void main() {
  group('applyJoker', () {
    test('double points double gains, penalties only on request', () {
      expect(applyJoker(const ScoreDelta(10), null).points, 10);
      expect(
        applyJoker(const ScoreDelta(10), const DoublePointsJoker()).points,
        20,
      );
      expect(
        applyJoker(const ScoreDelta(-5), const DoublePointsJoker()).points,
        -5,
      );
      expect(
        applyJoker(
          const ScoreDelta(-5),
          const DoublePointsJoker(doublePenalty: true),
        ).points,
        -10,
      );
      expect(
        applyJoker(const ScoreDelta(10), const ReduceOptionsJoker()).points,
        10,
      );
    });
  });

  group('reducibleOptionIds', () {
    test('hides all wrong options but half of them, never the solution', () {
      final hidden = mc.reducibleOptionIds('seed')!;
      expect(hidden, hasLength(2));
      expect(hidden, isNot(contains('b')));
      expect(mc.reducibleOptionIds('seed'), hidden);
      expect(
        mc.withoutOptions(hidden.toSet()).options.map((o) => o.id),
        containsAll(['b']),
      );
      expect(mc.withoutOptions(hidden.toSet()).options, hasLength(2));
    });

    test('needs a single answer, three options and the solution', () {
      expect(mc.redacted().reducibleOptionIds('seed'), isNull);
      expect(mc.redacted().reducible, isTrue);
      expect(tf.reducible, isFalse);
      expect(tf.reducibleOptionIds('seed'), isNull);
      const multi = MultipleChoiceQuestion(
        id: 'm',
        prompt: 'm',
        options: [
          AnswerOption(id: 'a', label: 'A'),
          AnswerOption(id: 'b', label: 'B'),
          AnswerOption(id: 'c', label: 'C'),
        ],
        correctOptionIds: ['a', 'b'],
        allowMultipleAnswers: true,
      );
      expect(multi.reducible, isFalse);
    });
  });

  group('standard engine', () {
    late QuizEngineBloc engine;
    Future<void> send(QuizEngineEvent event) async {
      engine.add(event);
      await pumpEventQueue();
    }

    Future<void> choose(String player, String option) => send(
      SubmitAnswerEvent(
        MultipleChoiceAnswer(
          playerId: player,
          questionId: 'q',
          clientTimestampMicros: kEpoch,
          clockOffsetMicros: 0,
          optionId: option,
        ),
      ),
    );

    setUp(() async {
      engine = QuizEngineBloc(
        questionBank: const [mc, tf],
        teams: teams,
        mode: const TeamMode(),
        jokers: const [DoublePointsJoker(), ReduceOptionsJoker()],
        answerCountdown: Duration.zero,
        now: () => kEpoch,
      );
      await send(const StartGameEvent());
      for (final (id, team) in [('p1', 'a'), ('p2', 'b')]) {
        await send(PlayerJoinedEvent(Player(id: id, name: id, teamId: team)));
      }
      await send(const StartRoundEvent('q'));
    });
    tearDown(() => engine.close());

    test('double points count twice for the playing team only', () async {
      await send(const UseJokerEvent(jokerId: 'doublePoints', playerId: 'p1'));
      expect(engine.state.game.jokers!.plays, hasLength(1));
      await choose('p1', 'b');
      await choose('p2', 'b');
      await send(const EndRoundEvent());
      final scores = engine.state.game.scores;
      expect(scores.scoreOf('p1'), 20);
      expect(scores.scoreOf('p2'), 10);
    });

    test('a joker is played before the team answers, once', () async {
      await choose('p1', 'a');
      await send(const UseJokerEvent(jokerId: 'doublePoints', playerId: 'p1'));
      expect(engine.state.game.jokers!.plays, isEmpty);
      await send(const UseJokerEvent(jokerId: 'doublePoints', playerId: 'p2'));
      await send(const UseJokerEvent(jokerId: 'reduceOptions', playerId: 'p2'));
      expect(engine.state.game.jokers!.plays, hasLength(1));
      await send(const EndRoundEvent());
      // Wrong answer without doublePenalty: the penalty stays single.
      expect(engine.state.game.scores.scoreOf('p1'), -5);
      // Used up: no second double points in the next question.
      await send(const NextQuestionEvent());
      await send(const UseJokerEvent(jokerId: 'doublePoints', playerId: 'p2'));
      expect(engine.state.game.jokers!.plays, isEmpty);
    });

    test('reduced options reach only the playing team', () async {
      await send(const UseJokerEvent(jokerId: 'reduceOptions', playerId: 'p1'));
      final game = engine.state.game;
      final hidden = game.jokers!.hiddenOptionsFor('a');
      expect(hidden, hasLength(2));
      expect(hidden, isNot(contains('b')));
      final guest = game.redactedForPlayers();
      expect(guest.jokers!.hiddenOptionsFor('a'), isEmpty);
      expect(guest.jokers!.plays, hasLength(1));
      expect(
        game.personalizedFor(guest, 'p1').jokers!.hiddenOptionsFor('a'),
        hidden,
      );
      expect(
        game.personalizedFor(guest, 'p2').jokers!.hiddenOptionsFor('a'),
        isEmpty,
      );
    });

    test('questions that cannot be reduced reject the joker', () async {
      await send(const EndRoundEvent());
      await send(const NextQuestionEvent());
      expect(engine.state.game.round.question?.id, 'tf');
      await send(const UseJokerEvent(jokerId: 'reduceOptions', playerId: 'p1'));
      expect(engine.state.game.jokers!.plays, isEmpty);
    });

    test('the host can take a joker back until the reveal', () async {
      await send(const UseJokerEvent(jokerId: 'doublePoints', teamId: 'a'));
      await send(const RevokeJokerEvent(teamId: 'a', jokerId: 'doublePoints'));
      expect(engine.state.game.jokers!.plays, isEmpty);
      expect(
        engine.state.game.jokers!.remainingFor('a', const DoublePointsJoker()),
        1,
      );
    });
  });

  test('a Daily Double takes no jokers', () {
    const board = JeopardyBoard(
      rowPoints: [100],
      categories: [
        JeopardyCategory(
          name: 'X',
          cells: [JeopardyCell(questionId: 'q', isDailyDouble: true)],
        ),
      ],
    );
    final game = GameState(
      mode: const TeamMode(),
      teams: teams,
      jokers: const JokerState(jokers: [DoublePointsJoker()]),
      jeopardy: JeopardyState(
        board: board,
        turnOrder: const ['a', 'b'],
        currentTeamId: 'a',
        activePoints: 100,
        activeIsDailyDouble: true,
      ),
      round: const RoundState(
        question: mc,
        status: RoundStatus.acceptingAnswers,
      ),
    );
    expect(
      game.answeringJokerProblem(const DoublePointsJoker(), 'a'),
      isNotNull,
    );
    expect(
      game
          .copyWith(
            jeopardy: game.jeopardy!.copyWith(activeIsDailyDouble: false),
          )
          .answeringJokerProblem(const DoublePointsJoker(), 'a'),
      isNull,
    );
  });

  group('schema 20', () {
    Map<String, Object?> file(int version) => {
      'schemaVersion': version,
      'id': 'quiz',
      'name': 'Jokers',
      'description': 'd',
      'category': 'c',
      'createdAtMicros': kEpoch,
      'updatedAtMicros': kEpoch,
      'questions': [mc.toJson()],
      'teams': const [],
      'jokers': [const DoublePointsJoker(doublePenalty: true).toJson()],
    };

    test('round-trips the new jokers', () {
      final quiz = parseQuizImport(jsonEncode(file(20)));
      expect(quiz.jokers, [const DoublePointsJoker(doublePenalty: true)]);
      expect(quiz.validationErrors(), isEmpty);
      expect(Quiz.fromJson(quiz.toJson()).jokers, [
        const DoublePointsJoker(doublePenalty: true),
      ]);
    });

    test('older files cannot carry them', () {
      expect(() => parseQuizImport(jsonEncode(file(19))), throwsA(anything));
    });

    test('poker quizzes reject them', () {
      final quiz = parseQuizImport(jsonEncode(file(20)));
      expect(
        quiz.copyWith(format: const PokerFormat()).validationErrors(),
        isNotEmpty,
      );
    });
  });
}
