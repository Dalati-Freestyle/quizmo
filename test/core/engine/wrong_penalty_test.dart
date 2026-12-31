import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/engine/scoring_rules.dart';
import 'package:quizmo/core/models/models.dart';

const _first = TrueFalseQuestion(
  id: 'q1',
  prompt: 'One?',
  correctAnswer: true,
  scoringRule: FixedPointsRule(correctPoints: 200, wrongPoints: -5),
);
const _second = TrueFalseQuestion(
  id: 'q2',
  prompt: 'Two?',
  correctAnswer: true,
  scoringRule: FixedPointsRule(correctPoints: 40, wrongPoints: -5),
);
const _buzzer = BuzzerQuestion(
  id: 'q3',
  prompt: 'Buzz?',
  expectedAnswer: 'Yes',
  scoringRule: FirstBuzzerRule(points: 100, penalty: -5, rankDecay: 0),
);

const _teams = {'a': Team(id: 'a', name: 'A'), 'b': Team(id: 'b', name: 'B')};

Quiz _quiz(QuizFormat format) => Quiz(
  id: 'quiz',
  name: 'Quiz',
  description: 'Test',
  category: 'Test',
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
  questions: const [_first, _second],
  teams: _teams.values.toList(),
  format: format,
);

JeopardyBoard _board({WrongPenalty? penalty, bool penalize = true}) =>
    JeopardyBoard(
      rowPoints: const [100, 300, 500],
      penalizeWrongAnswers: penalize,
      wrongPenalty: penalty,
      answerers: BoardAnswerers.everybody,
      categories: const [
        JeopardyCategory(
          name: 'Test',
          cells: [
            JeopardyCell(questionId: 'q1'),
            JeopardyCell(questionId: 'q2'),
            JeopardyCell(questionId: 'q3', isDailyDouble: true),
          ],
        ),
      ],
    );

void main() {
  group('evaluateSubmission', () {
    const wrong = ScoringContext(
      isCorrect: false,
      elapsed: Duration(seconds: 5),
      timeLimit: Duration(seconds: 10),
    );
    int points(WrongPenalty? penalty, {int total = 0}) => evaluateSubmission(
      const SpeedBonusRule(basePoints: 10, maxSpeedBonus: 10, wrongPoints: -3),
      wrong,
      penalty: penalty,
      total: total,
    ).points;

    test('without a penalty the rule of the question decides', () {
      expect(points(null, total: 100), -3);
    });
    test('a fixed value, a share of the question, a share of the total', () {
      expect(points(const FixedPenalty(7)), -7);
      // 10 + half of the speed bonus would have been 15.
      expect(points(const QuestionSharePenalty(100)), -15);
      expect(points(const QuestionSharePenalty(20)), -3);
      expect(points(const TotalSharePenalty(10), total: 250), -25);
    });
    test('who has no points loses no share of them', () {
      expect(points(const TotalSharePenalty(50)), 0);
      expect(points(const TotalSharePenalty(50), total: -40), 0);
    });
    test('right answers are untouched', () {
      expect(
        evaluateSubmission(
          const FixedPointsRule(),
          wrong.asCorrect(),
          penalty: const FixedPenalty(7),
        ).points,
        10,
      );
    });
  });

  late QuizEngineBloc engine;
  Future<void> send(QuizEngineEvent event) async {
    engine.add(event);
    await pumpEventQueue();
  }

  Future<void> start({WrongPenalty? penalty, JeopardyBoard? board}) async {
    engine = QuizEngineBloc(
      questionBank: const [_first, _second, _buzzer],
      mode: const TeamMode(),
      teams: _teams,
      wrongPenalty: penalty,
      jeopardyBoard: board,
      buzzerGraceWindow: const Duration(days: 1),
      now: () => 1000000,
    );
    addTearDown(engine.close);
    // Two players in team a: the total of the team counts, not of the player.
    for (final (id, team) in [('a1', 'a'), ('a2', 'a'), ('b1', 'b')]) {
      await send(PlayerJoinedEvent(Player(id: id, name: id, teamId: team)));
    }
    await send(const StartGameEvent());
  }

  Future<void> play(String question, Map<String, bool> answers) async {
    await send(
      engine.state.game.jeopardy == null
          ? StartRoundEvent(question)
          : SelectJeopardyCellEvent(question),
    );
    for (final MapEntry(:key, :value) in answers.entries) {
      await send(
        SubmitAnswerEvent(
          TrueFalseAnswer(
            playerId: key,
            questionId: question,
            clientTimestampMicros: 1000000,
            clockOffsetMicros: 0,
            value: value,
          ),
        ),
      );
    }
    if (engine.state.game.round.status != RoundStatus.revealed) {
      await send(const RevealRoundEvent());
    }
  }

  test('a share of the total takes the total of the whole team', () async {
    await start(penalty: const TotalSharePenalty(10));
    await play('q1', {'a1': true, 'b1': false});
    expect(engine.state.game.teamScores, {'a': 200, 'b': 0});
    await play('q2', {'a2': false, 'b1': true});
    expect(engine.state.game.teamScores, {'a': 180, 'b': 40});
  });

  test('buzzer questions use the penalty too', () async {
    await start(penalty: const QuestionSharePenalty(50));
    await send(const StartRoundEvent('q3'));
    await send(
      const BuzzerPressEvent(
        BuzzerPress(
          playerId: 'b1',
          questionId: 'q3',
          clientTimestampMicros: 1000000,
          clockOffsetMicros: 0,
        ),
      ),
    );
    await send(const LockBuzzerEvent());
    await send(const JudgeBuzzerEvent(wasCorrect: false));
    expect(engine.state.game.teamScores['b'], -50);
  });

  test('on a board: only when switched on, the row without a value', () async {
    await start(board: _board(penalty: const FixedPenalty(30)));
    await play('q1', {'a1': false, 'b1': true});
    expect(engine.state.game.teamScores, {'a': -30, 'b': 100});

    await start(board: _board(penalty: const QuestionSharePenalty(50)));
    await play('q2', {'a1': false, 'b1': true});
    expect(engine.state.game.teamScores, {'a': -150, 'b': 300});

    await start(board: _board());
    await play('q1', {'a1': false, 'b1': true});
    expect(engine.state.game.teamScores['a'], -100);

    await start(
      board: _board(penalty: const FixedPenalty(30), penalize: false),
    );
    await play('q1', {'a1': false, 'b1': true});
    expect(engine.state.game.teamScores['a'], 0);
  });

  test('a Daily Double always costs its wager', () async {
    await start(board: _board(penalty: const FixedPenalty(1)));
    await send(const SelectJeopardyCellEvent('q3'));
    await send(const PlaceDailyDoubleWagerEvent(80));
    await send(
      const BuzzerPressEvent(
        BuzzerPress(
          playerId: 'a1',
          questionId: 'q3',
          clientTimestampMicros: 1000000,
          clockOffsetMicros: 0,
        ),
      ),
    );
    await send(const LockBuzzerEvent());
    await send(const JudgeBuzzerEvent(wasCorrect: false));
    expect(engine.state.game.teamScores['a'], -80);
  });

  test('saved games and a new start keep the penalty', () async {
    await start(penalty: const FixedPenalty(9));
    expect(
      GameState.fromJson(engine.state.game.toJson()).wrongPenalty,
      const FixedPenalty(9),
    );
    await send(const ResetGameEvent());
    expect(engine.state.game.wrongPenalty, const FixedPenalty(9));
  });

  test('files keep every penalty; schema 31 refuses it', () {
    for (final penalty in const [
      FixedPenalty(50),
      QuestionSharePenalty(25),
      TotalSharePenalty(10),
    ]) {
      for (final format in [
        StandardFormat(wrongPenalty: penalty),
        KnockoutFormat(wrongPenalty: penalty),
        JeopardyFormat(
          JeopardyBoard(
            rowPoints: const [100],
            wrongPenalty: penalty,
            categories: const [
              JeopardyCategory(
                name: 'Test',
                cells: [JeopardyCell(questionId: 'q1')],
              ),
            ],
          ),
        ),
      ]) {
        final json = jsonDecode(
          jsonEncode(_quiz(format).toJson()),
        ) as Map<String, dynamic>;
        expect(Quiz.fromJson(json).format, format);
        expect(
          () => Quiz.fromJson({...json, 'schemaVersion': 31}),
          throwsA(isA<JsonContractException>()),
        );
      }
    }
  });

  test('impossible values are refused', () {
    for (final penalty in const [
      FixedPenalty(0),
      FixedPenalty(1000001),
      QuestionSharePenalty(0),
      QuestionSharePenalty(101),
      TotalSharePenalty(101),
    ]) {
      expect(
        _quiz(StandardFormat(wrongPenalty: penalty)).validationErrors(),
        hasLength(1),
      );
    }
  });
}
