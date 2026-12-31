import 'dart:convert';

import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';

const _questions = [
  BuzzerQuestion(id: 'buzz', prompt: 'Buzz?', expectedAnswer: 'Yes'),
  BuzzerQuestion(id: 'double', prompt: 'Double?', expectedAnswer: 'Yes'),
  TrueFalseQuestion(id: 'tf', prompt: 'True?', correctAnswer: true),
];

const _teams = {'a': Team(id: 'a', name: 'A'), 'b': Team(id: 'b', name: 'B')};

JeopardyBoard _board({bool buzzerForAll = true}) => JeopardyBoard(
  rowPoints: const [100, 200, 300],
  penalizeWrongAnswers: true,
  buzzerForAll: buzzerForAll,
  categories: const [
    JeopardyCategory(
      name: 'Test',
      cells: [
        JeopardyCell(questionId: 'buzz'),
        JeopardyCell(questionId: 'double', isDailyDouble: true),
        JeopardyCell(questionId: 'tf'),
      ],
    ),
  ],
);

void main() {
  late QuizEngineBloc engine;

  Future<void> send(QuizEngineEvent event) async {
    engine.add(event);
    await pumpEventQueue();
  }

  Future<void> buzz(String id, {String question = 'buzz'}) async {
    await send(
      BuzzerPressEvent(
        BuzzerPress(
          playerId: id,
          questionId: question,
          clientTimestampMicros: 1000000,
          clockOffsetMicros: 0,
        ),
      ),
    );
    await send(const LockBuzzerEvent());
  }

  Future<void> start(JeopardyBoard board) async {
    engine = QuizEngineBloc(
      questionBank: _questions,
      mode: const TeamMode(),
      teams: _teams,
      jeopardyBoard: board,
      buzzerGraceWindow: const Duration(days: 1),
      now: () => 1000000,
    );
    addTearDown(engine.close);
    for (final id in ['a', 'b']) {
      await send(PlayerJoinedEvent(Player(id: id, name: id, teamId: id)));
    }
    await send(const StartGameEvent());
  }

  GameState guests() =>
      GameState.fromJson(engine.state.game.redactedForPlayers().toJson());

  test('everybody may buzz at once, but only the picking team picks', () async {
    await start(_board());
    expect(engine.state.game.mayPickQuestion('a'), isTrue);
    expect(engine.state.game.mayPickQuestion('b'), isFalse);
    await send(const SelectJeopardyCellEvent('buzz'));
    expect(guests().mayAnswerQuestion('a'), isTrue);
    expect(guests().mayAnswerQuestion('b'), isTrue);

    await buzz('b');
    expect(engine.state.game.round.activePlayerId, 'b');
    await send(const JudgeBuzzerEvent(wasCorrect: true));
    expect(engine.state.game.teamScores['b'], 100);
    expect(engine.state.game.round.status, RoundStatus.revealed);
    expect(engine.state.game.jeopardy!.currentTeamId, 'b');
  });

  test('after a miss the others go on, without a steal round', () async {
    await start(_board());
    await send(const SelectJeopardyCellEvent('buzz'));
    await buzz('a');
    await send(const JudgeBuzzerEvent(wasCorrect: false));
    expect(engine.state.game.teamScores['a'], -100);
    expect(engine.state.game.jeopardy!.isStealRound, isFalse);
    // The host opens the buzzer again, or it opens by itself.
    await send(const ReopenBuzzerEvent());
    await buzz('a');
    expect(engine.state.game.round.activePlayerId, isNull);
    await buzz('b');
    expect(engine.state.game.round.activePlayerId, 'b');
  });

  test('nobody buzzed: the question ends instead of a steal round', () async {
    await start(_board());
    await send(const SelectJeopardyCellEvent('buzz'));
    await send(const RevealRoundEvent());
    expect(engine.state.game.round.status, RoundStatus.revealed);
  });

  test(
    'other questions and Daily Doubles stay with the picking team',
    () async {
      await start(_board());
      await send(const SelectJeopardyCellEvent('tf'));
      expect(engine.state.game.mayAnswerQuestion('b'), isFalse);
      await send(const EndRoundEvent());
      // Now team b picks the Daily Double.
      await send(const SelectJeopardyCellEvent('double'));
      await send(const PlaceDailyDoubleWagerEvent(50));
      expect(engine.state.game.mayAnswerQuestion('b'), isTrue);
      expect(engine.state.game.mayAnswerQuestion('a'), isFalse);
    },
  );

  test('without the rule the picking team answers first', () async {
    await start(_board(buzzerForAll: false));
    await send(const SelectJeopardyCellEvent('buzz'));
    expect(engine.state.game.mayAnswerQuestion('a'), isTrue);
    expect(engine.state.game.mayAnswerQuestion('b'), isFalse);
  });

  test('no cell is picked after the end', () async {
    await start(_board());
    await send(const FinishQuizEvent(early: true));
    expect(engine.state.game.mayPickQuestion('a'), isFalse);
    await send(const SelectJeopardyCellEvent('buzz'));
    expect(engine.state.game.round.status, RoundStatus.idle);
  });

  test(
    'the notice about a wrong answer has no English rest in German',
    () async {
      await start(_board());
      await send(const SelectJeopardyCellEvent('buzz'));
      await buzz('a');
      await send(const JudgeBuzzerEvent(wasCorrect: false));
      final text = const AppLocalizations(Locale('de'))
          .text(engine.state.notice!);
      expect(text, startsWith('a hat falsch geantwortet (-100).'));
    },
  );

  test('files keep the rule; schema 30 does not know it', () {
    final quiz = Quiz(
      id: 'quiz',
      name: 'Quiz',
      description: 'Test',
      category: 'Test',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
      questions: _questions,
      teams: _teams.values.toList(),
      format: JeopardyFormat(_board()),
    );
    Map<String, dynamic> file(Quiz quiz) =>
        jsonDecode(jsonEncode(quiz.toJson())) as Map<String, dynamic>;
    final json = file(quiz);
    expect(Quiz.fromJson(json).format, quiz.format);
    expect(
      () => Quiz.fromJson({...json, 'schemaVersion': 30}),
      throwsA(isA<JsonContractException>()),
    );
    ((json['format'] as Map)['board'] as Map).remove('buzzerForAll');
    final old = Quiz.fromJson({...json, 'schemaVersion': 30});
    expect((old.format as JeopardyFormat).board.buzzerForAll, isFalse);
  });
}
