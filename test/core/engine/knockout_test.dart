/// Knock-out format with lives per team (quiz schema 21, #102).
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/quiz_import_export.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';

const kEpoch = 1700000000000000;

TrueFalseQuestion tf(String id) =>
    TrueFalseQuestion(id: id, prompt: id, correctAnswer: true);

const buzz = BuzzerQuestion(id: 'buzz', prompt: 'Buzz', expectedAnswer: 'x');

const teams = {
  'a': Team(id: 'a', name: 'A'),
  'b': Team(id: 'b', name: 'B'),
  'c': Team(id: 'c', name: 'C'),
};

void main() {
  group('KnockoutState', () {
    const start = KnockoutState(startingLives: 2);

    test('a miss costs one life, a round only once', () {
      final next = start.settle(
        round: 1,
        ids: const ['a', 'b'],
        missed: const {'a'},
        question: 1,
      );
      expect(next.livesOf('a'), 1);
      expect(next.livesOf('b'), 2);
      expect(
        next.settle(
          round: 1,
          ids: const ['a', 'b'],
          missed: const {'a'},
          question: 1,
        ),
        next,
      );
    });

    test('the last life out records the question; out teams lose no more', () {
      var state = const KnockoutState(startingLives: 1);
      state = state.settle(
        round: 1,
        ids: const ['a', 'b', 'c'],
        missed: const {'a'},
        question: 4,
      );
      expect(state.isOut('a'), isTrue);
      expect(state.eliminations, {'a': 4});
      state = state.settle(
        round: 2,
        ids: const ['a', 'b', 'c'],
        missed: const {'a', 'b'},
        question: 5,
      );
      expect(state.livesOf('a'), 0);
      expect(state.eliminations, {'a': 4, 'b': 5});
      expect(state.winnerOf(const ['a', 'b', 'c']), 'c');
    });

    test('sudden death: nobody goes out when all remaining would', () {
      final state = const KnockoutState(startingLives: 1).settle(
        round: 1,
        ids: const ['a', 'b'],
        missed: const {'a', 'b'},
        question: 1,
      );
      expect(state.isOut('a'), isFalse);
      expect(state.isOut('b'), isFalse);
      expect(state.suddenDeaths, 1);
      expect(state.eliminations, isEmpty);
    });

    test('a host correction brings a team back', () {
      final out = const KnockoutState(startingLives: 1).settle(
        round: 1,
        ids: const ['a', 'b'],
        missed: const {'a'},
        question: 1,
      );
      final back = out.adjust('a', 1, question: 1);
      expect(back.isOut('a'), isFalse);
      expect(back.eliminations, isEmpty);
      expect(back.adjust('a', -5, question: 2).livesOf('a'), 0);
      expect(back.adjust('a', -5, question: 2).eliminations, {'a': 2});
    });
  });

  group('engine', () {
    late QuizEngineBloc engine;
    Future<void> send(QuizEngineEvent event) async {
      engine.add(event);
      await pumpEventQueue();
    }

    Future<void> answer(String player, String id, bool value) => send(
      SubmitAnswerEvent(
        TrueFalseAnswer(
          playerId: player,
          questionId: id,
          clientTimestampMicros: kEpoch,
          clockOffsetMicros: 0,
          value: value,
        ),
      ),
    );

    var now = kEpoch;
    setUp(() async {
      now = kEpoch;
      engine = QuizEngineBloc(
        questionBank: [tf('q1'), tf('q2'), buzz],
        teams: teams,
        mode: const TeamMode(),
        knockoutLives: 1,
        now: () => now,
      );
      await send(const StartGameEvent());
      for (final (id, team) in [('p1', 'a'), ('p2', 'b'), ('p3', 'c')]) {
        await send(PlayerJoinedEvent(Player(id: id, name: id, teamId: team)));
      }
    });
    tearDown(() => engine.close());

    test('wrong and missing answers cost a life at the reveal', () async {
      await send(const StartRoundEvent('q1'));
      await answer('p1', 'q1', true);
      await answer('p2', 'q1', false);
      await send(const EndRoundEvent());
      final knockout = engine.state.game.knockout!;
      expect(knockout.isOut('a'), isFalse);
      expect(knockout.isOut('b'), isTrue);
      expect(knockout.isOut('c'), isTrue);
      expect(knockout.winnerOf(engine.state.game.participantIds), 'a');
      final ranking = rankTeams(engine.state.game).map((e) => e.$1.id);
      expect(ranking.first, 'a');
      // Lives are public.
      expect(engine.state.game.redactedForPlayers().knockout, knockout);
    });

    test('buzzer questions only punish wrong attempts', () async {
      await send(const StartRoundEvent('buzz'));
      await send(
        const BuzzerPressEvent(
          BuzzerPress(
            playerId: 'p2',
            questionId: 'buzz',
            clientTimestampMicros: kEpoch,
            clockOffsetMicros: 0,
          ),
        ),
      );
      await send(const LockBuzzerEvent());
      await send(const JudgeBuzzerEvent(wasCorrect: false));
      await send(const RevealRoundEvent());
      final knockout = engine.state.game.knockout!;
      expect(knockout.isOut('b'), isTrue);
      expect(knockout.isOut('a'), isFalse);
      expect(knockout.isOut('c'), isFalse);
    });

    group('undoing a buzzer judgment that ended the round', () {
      Future<void> miss() async {
        await send(const StartRoundEvent('buzz'));
        for (final id in ['p1', 'p2', 'p3']) {
          await send(
            BuzzerPressEvent(
              BuzzerPress(
                playerId: id,
                questionId: 'buzz',
                clientTimestampMicros: kEpoch,
                clockOffsetMicros: 0,
              ),
            ),
          );
        }
        await send(const LockBuzzerEvent());
        await send(const JudgeBuzzerEvent(wasCorrect: false));
        await send(const LockBuzzerEvent());
        await send(const JudgeBuzzerEvent(wasCorrect: true));
      }

      test('gives the life back and settles the round again', () async {
        await miss();
        var game = engine.state.game;
        expect(game.round.status, RoundStatus.revealed);
        final out = game.participantIds.where(game.knockout!.isOut);
        expect(out, hasLength(1));

        await send(UndoCorrectionEvent(game.corrections.last.id));
        game = engine.state.game;
        expect(game.round.status, RoundStatus.locked);
        expect(game.participantIds.where(game.knockout!.isOut), isEmpty);
        expect(game.knockout!.settledRounds, isEmpty);

        await send(const JudgeBuzzerEvent(wasCorrect: false));
        await send(const RevealRoundEvent());
        game = engine.state.game;
        expect(game.participantIds.where(game.knockout!.isOut), hasLength(2));
      });

      test('released buzzers still belong to the same question', () async {
        await send(const StartRoundEvent('buzz'));
        await send(
          const BuzzerPressEvent(
            BuzzerPress(
              playerId: 'p2',
              questionId: 'buzz',
              clientTimestampMicros: kEpoch,
              clockOffsetMicros: 0,
            ),
          ),
        );
        await send(const LockBuzzerEvent());
        await send(const JudgeBuzzerEvent(wasCorrect: false));
        now += 1000000;
        await send(const ReopenBuzzerEvent());
        await send(const RevealRoundEvent());
        final game = engine.state.game;
        expect(game.reportRounds, hasLength(2));
        expect(game.playedQuestions(), 1);
        expect(game.knockout!.eliminations, {'b': 1});
      });

      test('is refused once the host changed lives', () async {
        await miss();
        final judged = engine.state.game.corrections.last;
        await send(const AdjustLivesEvent('a', 2));
        expect(engine.correctionUndoError(judged), isNotNull);
      });

      test('the judgment survives the save of the game', () async {
        await miss();
        final judged = engine.state.game.corrections.last;
        final json = jsonDecode(jsonEncode(judged.toJson()));
        expect(ManualCorrection.fromJson(json as Map<String, Object?>), judged);
      });
    });

    test('the host corrects lives between questions; reset restores', () async {
      await send(const AdjustLivesEvent('a', 2));
      expect(engine.state.game.knockout!.livesOf('a'), 3);
      await send(const StartRoundEvent('q1'));
      await send(const AdjustLivesEvent('a', -1));
      expect(engine.state.game.knockout!.livesOf('a'), 3);
      await send(const ResetGameEvent());
      expect(engine.state.game.knockout!.livesOf('a'), 1);
    });

    test('a knock-out cannot defer the reveal', () {
      expect(
        () => QuizEngineBloc(
          knockoutLives: 3,
          revealMode: SolutionRevealMode.atEnd,
        ),
        throwsArgumentError,
      );
    });
  });

  group('schema 21', () {
    Map<String, Object?> file(int version) => {
      'schemaVersion': version,
      'id': 'quiz',
      'name': 'Knock-out',
      'description': 'd',
      'category': 'c',
      'createdAtMicros': kEpoch,
      'updatedAtMicros': kEpoch,
      'questions': [tf('q1').toJson()],
      'teams': const [],
      'format': const KnockoutFormat(lives: 4).toJson(),
    };

    test('round-trips the format', () {
      final quiz = parseQuizImport(jsonEncode(file(21)));
      expect(quiz.format, const KnockoutFormat(lives: 4));
      expect(Quiz.fromJson(quiz.toJson()).format, quiz.format);
    });

    test('older files cannot use it, lives are validated', () {
      expect(() => parseQuizImport(jsonEncode(file(20))), throwsA(anything));
      final quiz = parseQuizImport(jsonEncode(file(21)));
      expect(
        quiz
            .copyWith(format: const KnockoutFormat(lives: 0))
            .validationErrors(),
        isNotEmpty,
      );
    });
  });
}
