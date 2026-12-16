/// Guests receive the score history of the question on stage only (#152):
/// the snapshot of a long game no longer grows with every question.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/game_protocol_builder.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/engine/scoring_rules.dart';
import 'package:quizmo/core/models/models.dart';

const kEpoch = 1700000000000000;

MultipleChoiceQuestion question(String id) => MultipleChoiceQuestion(
  id: id,
  prompt: id,
  options: const [
    AnswerOption(id: 'a', label: 'A'),
    AnswerOption(id: 'b', label: 'B'),
  ],
  correctOptionId: 'a',
  scoringRule: const FixedPointsRule(correctPoints: 10),
);

void main() {
  group('ScoreState.forGuests', () {
    const board = ScoreState(
      byPlayer: {'p': 25},
      history: [
        ScoreEvent(
          playerId: 'p',
          questionId: 'q1',
          points: 10,
          reason: 'r',
          atHostMicros: 1,
        ),
        ScoreEvent(
          playerId: 'p',
          questionId: '',
          points: 5,
          reason: 'manual',
          atHostMicros: 2,
        ),
        ScoreEvent(
          playerId: 'p',
          questionId: 'q2',
          points: 10,
          reason: 'r',
          atHostMicros: 3,
        ),
      ],
    );

    test('keeps the question on stage and bookings without question', () {
      final guest = board.forGuests(questionId: 'q2', complete: false);
      expect(guest.history.map((e) => e.atHostMicros), [2, 3]);
      expect(guest.byPlayer, board.byPlayer);
    });

    test('between questions only bookings without question remain', () {
      final guest = board.forGuests(questionId: null, complete: false);
      expect(guest.history.map((e) => e.atHostMicros), [2]);
    });

    test('a finished game keeps everything', () {
      expect(board.forGuests(questionId: null, complete: true), same(board));
    });
  });

  test('guest snapshots of a running game carry one question', () async {
    var now = kEpoch;
    final engine = QuizEngineBloc(
      questionBank: [question('q1'), question('q2'), question('q3')],
      answerCountdown: Duration.zero,
      now: () => now,
    );
    addTearDown(engine.close);
    Future<void> send(QuizEngineEvent event) async {
      engine.add(event);
      await pumpEventQueue();
    }

    await send(const StartGameEvent());
    for (final id in ['p1', 'p2']) {
      await send(PlayerJoinedEvent(Player(id: id, name: id)));
    }
    for (final id in ['q1', 'q2']) {
      await send(StartRoundEvent(id));
      for (final player in ['p1', 'p2']) {
        now += 1000;
        await send(
          SubmitAnswerEvent(
            MultipleChoiceAnswer(
              playerId: player,
              questionId: id,
              clientTimestampMicros: now,
              clockOffsetMicros: 0,
              optionId: 'a',
            ),
          ),
        );
      }
      await send(const EndRoundEvent());
    }
    final host = engine.state.game;
    expect(host.scores.history, hasLength(4));
    final guest = guestSnapshotOf(host, title: 'Quiz');
    expect(guest.scores.history.map((e) => e.questionId).toSet(), {
      host.round.question?.id,
    });
    expect(guest.scores.byPlayer, host.scores.byPlayer);

    await send(const StartRoundEvent('q3'));
    final next = guestSnapshotOf(engine.state.game, title: 'Quiz');
    expect(next.scores.history, isEmpty);
    expect(next.scores.byPlayer, host.scores.byPlayer);
  });
}
