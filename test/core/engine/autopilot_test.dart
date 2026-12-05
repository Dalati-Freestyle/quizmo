/// Autopilot: a quiz without a quizmaster (#103). Only ordinary engine
/// events, simulated with the preview's clock.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/simulation/simulation_clock.dart';

const tf = TrueFalseQuestion(
  id: 'tf',
  prompt: 'TF',
  correctAnswer: true,
  timeLimit: Duration(seconds: 10),
);
const open = ShortAnswerQuestion(
  id: 'open',
  prompt: 'Open',
  acceptedAnswers: ['x'],
  timeLimit: Duration.zero,
);
const buzz = BuzzerQuestion(id: 'buzz', prompt: 'Buzz', expectedAnswer: 'b');

void main() {
  test('only questions without a judge are played', () {
    const game = GameState(questionBank: [buzz, tf, open], isStarted: true);
    expect(autopilotPlays(game, buzz), isFalse);
    expect(autopilotPlays(game, tf), isTrue);
    expect(autopilotNextQuestion(game)?.id, 'tf');
    expect(
      autopilotNextQuestion(game.copyWith(completedQuestionIds: {'tf'}))?.id,
      'open',
    );
    expect(autopilotPlays(game.copyWith(verbalAnswers: true), tf), isFalse);
  });

  test('plays a whole quiz with pauses, then finishes it', () async {
    final clock = SimulationClock();
    final engine = QuizEngineBloc(
      questionBank: const [tf, buzz, open],
      now: () => clock.nowMicros,
      createTimer: clock.schedule,
    );
    addTearDown(engine.close);
    Future<void> send(QuizEngineEvent event) async {
      engine.add(event);
      await pumpEventQueue();
    }

    await send(const StartGameEvent());
    await send(const PlayerJoinedEvent(Player(id: 'p', name: 'P')));
    engine.autopilot.start(
      const AutopilotSettings(
        pauseBeforeQuestion: Duration(seconds: 2),
        pauseAfterReveal: Duration(seconds: 3),
        openAnswerTime: Duration(seconds: 20),
      ),
    );
    expect(engine.autopilot.planned?.event, const StartRoundEvent('tf'));
    await clock.advance(const Duration(seconds: 2));
    expect(engine.state.game.round.question?.id, 'tf');
    // The engine's own time limit closes the question, the autopilot shows
    // the solution.
    await clock.advance(const Duration(seconds: 13));
    expect(engine.state.game.round.status, RoundStatus.revealed);
    // After the solution pause the buzzer question is skipped.
    await clock.advance(const Duration(seconds: 3));
    expect(engine.state.game.round.question?.id, 'open');
    // Without a time limit the autopilot closes it.
    await clock.advance(const Duration(seconds: 21));
    expect(engine.state.game.completedQuestionIds, contains('open'));
    await clock.advance(const Duration(seconds: 3));
    expect(engine.state.game.isFinished, isTrue);
    expect(engine.state.game.completedQuestionIds, isNot(contains('buzz')));
  });

  test('the host can take over at any time', () async {
    final clock = SimulationClock();
    final engine = QuizEngineBloc(
      questionBank: const [tf],
      now: () => clock.nowMicros,
      createTimer: clock.schedule,
    );
    addTearDown(engine.close);
    engine.add(const StartGameEvent());
    await pumpEventQueue();
    engine.autopilot.start();
    expect(engine.autopilot.enabled, isTrue);
    engine.autopilot.stop();
    await clock.advance(const Duration(seconds: 30));
    expect(engine.state.game.round.question, isNull);
    expect(engine.autopilot.planned, isNull);
  });
}
