import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/game_protocol_builder.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';

const _a = ProgressSeries(
  id: 'a',
  name: 'A',
  isTeam: true,
  values: [100, 120, 140, 900],
);
const _b = ProgressSeries(
  id: 'b',
  name: 'B',
  isTeam: true,
  values: [100, null, 80, 60],
);

void main() {
  test('a window cuts the series and splits them at gaps', () {
    final all = ScoreChartWindow.all(const [_a, _b]);
    expect(all.start, 0);
    expect(all.end, 3);
    expect(all.runsOf(_b), [
      [(phase: 0, value: 100)],
      [(phase: 2, value: 80), (phase: 3, value: 60)],
    ]);
    final early = ScoreChartWindow(const [_a, _b], start: 1, end: 2);
    expect(early.runsOf(_a).single.length, 2);
    expect(early.runsOf(_b).single, [(phase: 2, value: 80)]);
  });

  test('the axis follows the window, so a final jump does not flatten it', () {
    final all = ScoreChartWindow.all(const [_a, _b]).axis;
    expect(all.max, greaterThanOrEqualTo(900));
    final early = ScoreChartWindow(const [_a, _b], start: 0, end: 2).axis;
    expect(early.max, lessThan(200));
    expect(early.min, lessThanOrEqualTo(80));
    expect(early.ticks.first, early.min);
    expect(early.ticks.last, early.max);
    expect(early.fraction(early.min), 0);
    expect(early.fraction(early.max), 1);
  });

  test('round steps include zero when it is close', () {
    expect(ChartAxis.nice(3, 47), const ChartAxis(0, 50, 10));
    expect(ChartAxis.nice(5, 5).ticks, isNotEmpty);
    expect(ChartAxis.nice(-30, 20).min, lessThanOrEqualTo(-30));
  });

  test('values and changes at one question for the tooltip', () {
    final at = ScoreChartWindow.all(const [_a, _b]).at(2);
    expect(at.first.value, 140);
    expect(at.first.change, 20);
    expect(at.last.value, 80);
    expect(at.last.change, isNull);
    expect(ScoreChartWindow(const [_a], start: 2, end: 9).clamped().end, 3);
  });

  test('the protocol carries the progress of every team', () async {
    final engine = QuizEngineBloc(
      questionBank: const [
        TrueFalseQuestion(id: 'q1', prompt: 'One', correctAnswer: true),
        TrueFalseQuestion(id: 'q2', prompt: 'Two', correctAnswer: true),
      ],
      teams: const {
        'a': Team(id: 'a', name: 'A', colorValue: 0xFF3F6FD8),
        'b': Team(id: 'b', name: 'B'),
      },
      pokerStartingChips: 50,
    );
    addTearDown(engine.close);
    Future<void> send(QuizEngineEvent event) async {
      engine.add(event);
      await pumpEventQueue();
    }

    await send(
      const PlayerJoinedEvent(Player(id: 'pa', name: 'pa', teamId: 'a')),
    );
    await send(
      const PlayerJoinedEvent(Player(id: 'pb', name: 'pb', teamId: 'b')),
    );
    await send(const StartGameEvent());
    for (final id in ['q1', 'q2']) {
      await send(StartRoundEvent(id));
      await send(
        PlacePokerWagerEvent(playerId: 'pa', questionId: id, wager: 10),
      );
      await send(const OpenPokerAnswersEvent());
      await send(
        SubmitAnswerEvent(
          TrueFalseAnswer(
            playerId: 'pa',
            questionId: id,
            clientTimestampMicros: 0,
            clockOffsetMicros: 0,
            value: true,
          ),
        ),
      );
      await send(const RevealRoundEvent());
    }
    final protocol = buildGameProtocol(engine.state.game, title: 'Quiz');
    final a = protocol.progress.firstWhere((s) => s.id == 'a');
    expect(a.values, [50, 60, 70]);
    expect(a.colorValue, 0xFF3F6FD8);
    expect(protocol.progress.first.id, 'a'); // ranked like the standings
    expect(
      GameProtocol.fromJson(protocol.toJson()).progress,
      protocol.progress,
    );
  });
}
