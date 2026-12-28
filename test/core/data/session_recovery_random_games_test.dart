import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/session_checkpoint.dart';
import 'package:quizmo/core/data/session_recovery.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/engine/scoring_rules.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/common/session_notifications.dart';

import '../../support/manual_timers.dart';

/// Every state a game can reach must be accepted by the recovery: a refused
/// save pauses the running game on every device. Random games in every format
/// look for states nobody thought of.
void main() {
  const games = int.fromEnvironment('games', defaultValue: 5);
  final formats = <String, QuizFormat>{
    'standard': const StandardFormat(),
    'reveal at the end': const StandardFormat(
      revealMode: SolutionRevealMode.atEnd,
    ),
    'jeopardy with steal': JeopardyFormat(_board(steal: true)),
    'jeopardy without steal': JeopardyFormat(_board(steal: false)),
    'poker': const PokerFormat(startingChips: 20, minStake: 1),
    'snowflake': const SnowflakeFormat(),
    'knock-out': const KnockoutFormat(lives: 2),
  };
  for (final MapEntry(key: name, value: format) in formats.entries) {
    test('random games can always be saved: $name', () async {
      for (var seed = 0; seed < games; seed++) {
        await _RandomGame(format, seed).play();
      }
    });
  }

  test('a wrong buzzer answer that opens the steal round is saved and can be '
      'undone', () async {
    final game = _RandomGame(JeopardyFormat(_board(steal: true)), 0);
    await game.start();
    await game.send(const SetJeopardyTurnEvent('a'));
    await game.send(const SelectJeopardyCellEvent('buzz'));
    final before = game.engine.state.game.round;
    expect(before.question?.id, 'buzz');
    await game.send(game.press('a1'));
    await game.send(const LockBuzzerEvent());
    await game.send(const JudgeBuzzerEvent(wasCorrect: false));
    expect(game.engine.state.game.jeopardy!.isStealRound, isTrue);
    await game.send(
      UndoCorrectionEvent(game.engine.state.game.corrections.last.id),
    );
    expect(game.engine.state.game.jeopardy!.isStealRound, isFalse);
    expect(game.engine.state.game.jeopardy!.missedId, isNull);
    await game.engine.close();
  });

  test(
    'after a steal the first team reads that its answer was wrong',
    () async {
      final game = _RandomGame(JeopardyFormat(_board(steal: true)), 0);
      await game.start();
      for (final (cell, answers) in [('tf', true), ('text', false)]) {
        await game.send(const SetJeopardyTurnEvent('a'));
        await game.send(SelectJeopardyCellEvent(cell));
        if (answers) {
          await game.send(
            SubmitAnswerEvent(
              TrueFalseAnswer(
                playerId: 'a1',
                questionId: cell,
                clientTimestampMicros: game.timers.nowMicros,
                clockOffsetMicros: 0,
                value: false,
              ),
            ),
          );
        }
        await game.send(const RevealRoundEvent());
        expect(game.engine.state.game.jeopardy!.isStealRound, isTrue);
        await game.send(const RevealRoundEvent());
        expect(game.engine.state.game.round.status, RoundStatus.revealed);
        expect(
          roundFeedback(game.engine.state.game, 'a2'),
          startsWith(answers ? 'Leider falsch' : 'Keine Antwort'),
        );
      }
      await game.engine.close();
    },
  );
}

const _epoch = 1700000000000000;
const _limit = Duration(seconds: 10);
const _teams = {'a': Team(id: 'a', name: 'A'), 'b': Team(id: 'b', name: 'B')};
const _hints = [QuestionHint(text: 'One', cost: 3), QuestionHint(text: 'Two')];

const _choice = MultipleChoiceQuestion(
  id: 'choice',
  prompt: 'Which?',
  options: [
    AnswerOption(id: '0', label: 'A'),
    AnswerOption(id: '1', label: 'B'),
    AnswerOption(id: '2', label: 'C'),
  ],
  correctOptionId: '1',
  timeLimit: _limit,
  hints: _hints,
);
const _trueFalse = TrueFalseQuestion(
  id: 'tf',
  prompt: 'True?',
  correctAnswer: true,
  timeLimit: _limit,
  scoringRule: SpeedBonusRule(basePoints: 10, maxSpeedBonus: 10),
);

const _questions = <Question>[
  _trueFalse,
  _choice,
  BuzzerQuestion(id: 'buzz', prompt: 'Buzz?', hints: _hints),
  BuzzerQuestion(
    id: 'buzzEnds',
    prompt: 'Buzz until I end it?',
    hostEndsRound: true,
    lockOutOnMiss: false,
  ),
  BuzzerQuestion(id: 'buzzRetry', prompt: 'Retry?', retryLimit: 2),
  ShortAnswerQuestion(
    id: 'text',
    prompt: 'Capital?',
    acceptedAnswers: ['Berlin'],
    timeLimit: _limit,
  ),
  ShortAnswerQuestion(
    id: 'manual',
    prompt: 'Explain!',
    acceptedAnswers: ['Because'],
    manualGrading: true,
  ),
  EstimationQuestion(
    id: 'guess',
    prompt: 'How many?',
    correctValue: 100,
    zeroScale: 50,
  ),
];

JeopardyBoard _board({required bool steal}) => JeopardyBoard(
  categories: const [
    JeopardyCategory(
      name: 'One',
      cells: [
        JeopardyCell(questionId: 'tf'),
        JeopardyCell(questionId: 'choice', isDailyDouble: true),
        JeopardyCell(questionId: 'buzz'),
        JeopardyCell(questionId: 'buzzEnds'),
      ],
    ),
    JeopardyCategory(
      name: 'Two',
      cells: [
        JeopardyCell(questionId: 'text'),
        JeopardyCell(questionId: 'manual'),
        JeopardyCell(questionId: 'guess'),
        JeopardyCell(questionId: 'buzzRetry', isDailyDouble: true),
      ],
    ),
  ],
  rowPoints: const [100, 200, 300, 400],
  penalizeWrongAnswers: true,
  allowSteal: steal,
);

final class _RandomGame {
  _RandomGame(this.format, this.seed) : random = Random(seed) {
    final snowflake = format is SnowflakeFormat;
    quiz = Quiz(
      id: 'quiz',
      name: 'Random',
      description: 'Random games',
      category: 'Tests',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
      questions: snowflake
          ? [_choice.withoutSolution(), _trueFalse.withoutSolution()]
          : _questions,
      teams: _teams.values.toList(),
      format: format,
      jokers: [
        for (final joker in const <Joker>[
          DoublePointsJoker(),
          ReduceOptionsJoker(),
          ExtraTimeJoker(),
          AudienceJoker(),
          CreditJoker(),
          ForcedStakeJoker(),
        ])
          if (joker.isSupportedBy(format)) joker,
      ],
    );
    expect(quiz.validationErrors(), isEmpty);
    timers.nowMicros = _epoch;
    // Pokerchips need teams, every other format is also played alone.
    solo = format is! PokerFormat && seed.isOdd;
    engine = QuizEngineBloc(
      questionBank: quiz.questions,
      teams: quiz.teamsById,
      mode: solo ? const SoloMode() : const TeamMode(),
      jeopardyBoard: switch (format) {
        JeopardyFormat(:final board) => board,
        _ => null,
      },
      pokerStartingChips: switch (format) {
        PokerFormat(:final startingChips) => startingChips,
        _ => null,
      },
      pokerMinStake: switch (format) {
        PokerFormat(:final minStake) => minStake,
        _ => 0,
      },
      snowflakeScoring: switch (format) {
        SnowflakeFormat(:final scoring) => scoring,
        _ => null,
      },
      knockoutLives: switch (format) {
        KnockoutFormat(:final lives) => lives,
        _ => null,
      },
      revealMode: switch (format) {
        StandardFormat(:final revealMode) => revealMode,
        _ => SolutionRevealMode.afterEachQuestion,
      },
      jokers: quiz.jokers,
      autoContinueBuzzer: false,
      answerCountdown: QuizEngineBloc.defaultAnswerCountdown,
      recoverySessionId: 'recovery-session-123456789',
      now: () => timers.nowMicros,
      createTimer: timers.create,
      random: random,
    );
  }

  final QuizFormat format;
  final int seed;
  final Random random;
  final timers = ManualTimers();
  late final Quiz quiz;
  late final QuizEngineBloc engine;
  late final bool solo;
  final log = <String>[];

  Future<void> start() async {
    for (final (id, team) in [('a1', 'a'), ('a2', 'a'), ('b1', 'b')]) {
      engine.resumeTokenHashes[id] = hashResumeToken('private-$id');
      await send(
        PlayerJoinedEvent(Player(id: id, name: id, teamId: solo ? null : team)),
      );
    }
    await send(const StartGameEvent());
  }

  Future<void> play() async {
    await start();
    for (var step = 0; step < 90 && !engine.state.game.isFinished; step++) {
      final event = _next();
      if (event == null) {
        log.add('+4 s');
        timers.advance(const Duration(seconds: 4));
        await pumpEventQueue();
        _save();
      } else {
        await send(event);
      }
    }
    await engine.close();
  }

  Future<void> send(QuizEngineEvent event) async {
    log.add('$event'.split('\n').first);
    timers.advance(const Duration(milliseconds: 20));
    engine.add(event);
    await pumpEventQueue();
    _save();
  }

  void _save() {
    try {
      final checkpoint = SessionCheckpoint(
        sessionId: engine.recoverySessionId!,
        quiz: quiz,
        game: engine.state.game.copyWith(hostTimeMicros: engine.hostNowMicros),
        savedAtMicros: _epoch,
        resumeTokenHashes: Map.of(engine.resumeTokenHashes),
      )..validate();
      RecoveryRecord(checkpoint.encode(), jsonEncode(quiz.toJson())).decode();
    } on RecoveryException catch (error) {
      fail('Seed $seed: $error\n${log.join('\n')}');
    }
  }

  BuzzerPress _pressOf(String playerId) => BuzzerPress(
    playerId: playerId,
    questionId: engine.state.game.round.question!.id,
    clientTimestampMicros: timers.nowMicros,
    clockOffsetMicros: 0,
  );

  BuzzerPressEvent press(String playerId) =>
      BuzzerPressEvent(_pressOf(playerId));

  T _pick<T>(List<T> values) => values[random.nextInt(values.length)];

  /// What somebody does next, or `null` to let time pass.
  QuizEngineEvent? _next() {
    final game = engine.state.game;
    final round = game.round;
    final player = _pick(game.players.keys.toList());
    if (random.nextInt(8) == 0) return null;
    // Corrections, jokers and hints at any time, allowed or not.
    switch (random.nextInt(20)) {
      case 0 when game.corrections.isNotEmpty:
        return UndoCorrectionEvent(_pick(game.corrections).id);
      case 1:
        return CorrectScoreEvent(
          requestId: 'request-${log.length}',
          playerId: solo ? player : null,
          teamId: solo ? null : _pick(['a', 'b']),
          delta: _pick([-5, 5, 10]),
          reason: kNoReasonGiven,
        );
      case 2 when quiz.jokers.isNotEmpty && !solo:
        final team = _pick(['a', 'b']);
        final joker = _pick(quiz.jokers);
        return UseJokerEvent(
          jokerId: joker.id,
          teamId: team,
          targetTeamId: joker.needsTarget ? (team == 'a' ? 'b' : 'a') : null,
          questionId: round.question?.id,
          roundStartedAt: round.startedAtHostMicros,
        );
      case 3 when round.question != null:
        return ShowHintEvent(
          questionId: round.question!.id,
          shownHints: round.hintTimesMicros.length,
        );
      case 4 when round.hintTimesMicros.isNotEmpty:
        return TakeBackHintEvent(
          questionId: round.question!.id,
          shownHints: round.hintTimesMicros.length,
        );
      case 5 when game.knockout != null:
        return AdjustLivesEvent(_pick(game.participantIds.toList()), 1);
      case 6:
        return SetVerbalAnswersEvent(random.nextBool());
      case 7:
        return PlayerLeftEvent(player);
    }
    final jeopardy = game.jeopardy;
    if (jeopardy?.pendingDailyDoubleId case final id?) {
      return PlaceDailyDoubleWagerEvent(50, questionId: id);
    }
    if (game.poker?.betting ?? false) {
      if (game.poker!.questionHidden && random.nextBool()) {
        return const RevealPokerQuestionEvent();
      }
      return random.nextInt(3) == 0
          ? const OpenPokerAnswersEvent()
          : PlacePokerWagerEvent(
              playerId: player,
              wager: _pick([1, 4, 20]),
              roundStartedAt: round.startedAtHostMicros,
            );
    }
    if (round.question == null || round.status == RoundStatus.revealed) {
      final open = [
        for (final question in quiz.questions)
          if (!game.completedQuestionIds.contains(question.id)) question.id,
      ];
      if (jeopardy != null && open.isNotEmpty) {
        return SelectJeopardyCellEvent(_pick(open));
      }
      return const NextQuestionEvent();
    }
    final question = round.question!;
    if (question is BuzzerQuestion) {
      if (round.activePlayerId != null) {
        return JudgeBuzzerEvent(wasCorrect: random.nextInt(3) == 0);
      }
      if (round.status == RoundStatus.locked) {
        return random.nextInt(4) == 0
            ? const RevealRoundEvent()
            : ReopenBuzzerEvent(forAll: random.nextInt(4) == 0);
      }
      return round.buzzerQueue.isNotEmpty && random.nextBool()
          ? const LockBuzzerEvent()
          : press(player);
    }
    if (random.nextInt(6) == 0) {
      return random.nextBool()
          ? const RevealRoundEvent()
          : const EndRoundEvent();
    }
    if (round.status == RoundStatus.locked) {
      return JudgeAnswerEvent(
        playerId: player,
        questionId: question.id,
        startedAtHostMicros: round.startedAtHostMicros!,
        wasCorrect: random.nextBool(),
      );
    }
    return SubmitAnswerEvent(_answer(question, player));
  }

  AnswerSubmission _answer(Question question, String playerId) =>
      switch (question) {
        TrueFalseQuestion() => TrueFalseAnswer(
          playerId: playerId,
          questionId: question.id,
          clientTimestampMicros: timers.nowMicros,
          clockOffsetMicros: 0,
          value: random.nextBool(),
        ),
        MultipleChoiceQuestion() => MultipleChoiceAnswer(
          playerId: playerId,
          questionId: question.id,
          clientTimestampMicros: timers.nowMicros,
          clockOffsetMicros: 0,
          optionId: '${random.nextInt(3)}',
        ),
        EstimationQuestion() => EstimationAnswer(
          playerId: playerId,
          questionId: question.id,
          clientTimestampMicros: timers.nowMicros,
          clockOffsetMicros: 0,
          value: 80 + random.nextInt(40).toDouble(),
        ),
        _ => ShortAnswer(
          playerId: playerId,
          questionId: question.id,
          clientTimestampMicros: timers.nowMicros,
          clockOffsetMicros: 0,
          text: _pick(['Berlin', 'Bonn']),
        ),
      };
}
