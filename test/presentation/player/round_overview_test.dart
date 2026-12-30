/// What the TV tells the room is on the player's own device as well (#144):
/// how many answered, who scored, what the others answered, the standings.
library;

import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quizmo/core/data/game_protocol_builder.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/common/revealed_solution.dart';
import 'package:quizmo/presentation/player/player_page.dart';
import 'package:quizmo/presentation/player/player_session_cubit.dart';

const _start = 1700000000000000;

const _question = MultipleChoiceQuestion(
  id: 'q',
  prompt: 'Capital of France?',
  options: [
    AnswerOption(id: 'a', label: 'Paris'),
    AnswerOption(id: 'b', label: 'Rome'),
  ],
  correctOptionId: 'a',
  // No running clock, so the page settles.
  timeLimit: Duration.zero,
);

MultipleChoiceAnswer _answer(String playerId, String optionId) =>
    MultipleChoiceAnswer(
      playerId: playerId,
      questionId: 'q',
      clientTimestampMicros: _start + 1000,
      clockOffsetMicros: 0,
      optionId: optionId,
    );

ScoreEvent _points(String playerId, int points, {String questionId = 'q'}) =>
    ScoreEvent(
      playerId: playerId,
      questionId: questionId,
      points: points,
      reason: '',
      atHostMicros: _start,
    );

/// The host's game with Ada (`p0`) and [others] more players.
GameState _game({
  int others = 2,
  RoundStatus status = RoundStatus.acceptingAnswers,
  Question question = _question,
  Map<String, AnswerSubmission> answers = const {},
  ScoreState scores = const ScoreState(),
  bool verbal = false,
  GameMode mode = const SoloMode(),
  Map<String, Team> teams = const {},
  String? Function(int index)? teamOf,
}) => GameState(
  hostTimeMicros: _start,
  mode: mode,
  teams: teams,
  players: {
    for (var i = 0; i <= others; i++)
      'p$i': Player(
        id: 'p$i',
        name: i == 0 ? 'Ada' : 'Guest $i',
        teamId: teamOf?.call(i),
      ),
  },
  scores: scores,
  round: RoundState(
    question: question,
    status: status,
    startedAtHostMicros: _start,
    answers: answers,
    verbal: verbal,
  ),
);

/// Pumps the page of `p0` with what a guest receives of the first game; the
/// returned function sends the next one.
Future<Future<void> Function(GameState, {bool settle})> _pump(
  WidgetTester tester,
  GameState game, {
  Size size = const Size(390, 1600),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final snapshots = StreamController<GameState>.broadcast();
  addTearDown(snapshots.close);
  final cubit = PlayerSessionCubit.local(
    playerId: 'p0',
    initialGame: guestSnapshotOf(game, title: 'Quiz'),
    snapshots: snapshots.stream,
    send: (_) {},
    now: () => _start + 2000000,
  );
  addTearDown(cubit.close);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: BlocProvider.value(value: cubit, child: const LocalPlayerBoard()),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (next, {settle = true}) async {
    snapshots.add(guestSnapshotOf(next, title: 'Quiz'));
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }
  };
}

const _progress = ValueKey('round-progress');
const _overview = ValueKey('round-overview');
const _answers = ValueKey('round-answers');
const _standings = ValueKey('round-standings');

Finder _inside(Key key, Finder matching) =>
    find.descendant(of: find.byKey(key), matching: matching);

void main() {
  testWidgets('an open question tells how many answered and nothing more', (
    tester,
  ) async {
    final send = await _pump(tester, _game());
    expect(_inside(_progress, find.text('0 of 3 answered')), findsOneWidget);
    final option = find.text('Paris');
    final before = tester.getRect(option);

    await send(_game(answers: {'p1': _answer('p1', 'b')}));
    expect(_inside(_progress, find.text('1 of 3 answered')), findsOneWidget);
    expect(tester.getRect(option), before, reason: 'no control may move');
    expect(find.byKey(_overview), findsNothing);
    expect(find.textContaining('Guest 1'), findsNothing);
  });

  testWidgets('the reveal shows points, all answers and the standings', (
    tester,
  ) async {
    final send = await _pump(tester, _game());
    await send(
      _game(
        status: RoundStatus.revealed,
        answers: {'p1': _answer('p1', 'a'), 'p0': _answer('p0', 'b')},
        scores: ScoreState(
          byPlayer: const {'p0': 5, 'p1': 30, 'p2': 0},
          history: [
            _points('p0', 5, questionId: 'earlier'),
            _points('p1', 20, questionId: 'earlier'),
            _points('p1', 10),
          ],
        ),
      ),
    );
    expect(find.byKey(_progress), findsNothing);
    // Only the points of this question.
    expect(find.text('+10  Guest 1'), findsOneWidget);
    expect(find.textContaining('+5'), findsNothing);
    final rows = tester
        .widgetList<RevealedAnswerRow>(
          _inside(_answers, find.byType(RevealedAnswerRow)),
        )
        .toList();
    expect(rows.map((row) => row.name), ['Ada', 'Guest 1']);
    expect(rows.map((row) => row.own), [true, false]);
    expect(rows.map((row) => row.verdict), [
      AnswerVerdict.wrong,
      AnswerVerdict.correct,
    ]);
    expect(_inside(_standings, find.text('Guest 2')), findsOneWidget);
  });

  testWidgets('the overview waits for the drumroll of the verdict', (
    tester,
  ) async {
    final send = await _pump(tester, _game());
    await send(_game(status: RoundStatus.revealed), settle: false);
    double opacity() => tester
        .widget<Opacity>(
          find
              .ancestor(
                of: find.byKey(_overview),
                matching: find.byType(Opacity),
              )
              .first,
        )
        .opacity;
    expect(opacity(), 0);
    await tester.pumpAndSettle();
    expect(opacity(), 1);
  });

  testWidgets('a wide window keeps its standings beside the question only', (
    tester,
  ) async {
    await _pump(
      tester,
      _game(status: RoundStatus.revealed, answers: {'p1': _answer('p1', 'a')}),
      size: const Size(1200, 1600),
    );
    expect(find.byKey(_answers), findsOneWidget);
    expect(find.byKey(_standings), findsNothing);
    expect(find.text('Standings'), findsOneWidget);
  });

  testWidgets('long lists are cut, but never the own answer or place', (
    tester,
  ) async {
    await _pump(
      tester,
      _game(
        others: 11,
        status: RoundStatus.revealed,
        answers: {for (var i = 11; i >= 0; i--) 'p$i': _answer('p$i', 'a')},
        scores: ScoreState(
          byPlayer: {for (var i = 0; i <= 11; i++) 'p$i': i * 10},
        ),
      ),
      size: const Size(390, 2400),
    );
    final rows = _inside(_answers, find.byType(RevealedAnswerRow));
    expect(rows, findsNWidgets(8));
    expect(tester.widget<RevealedAnswerRow>(rows.first).name, 'Ada');
    expect(_inside(_answers, find.text('+4 more')), findsOneWidget);
    // Ada is last of twelve: five places, her own and six missing.
    expect(_inside(_standings, find.text('12.')), findsOneWidget);
    expect(_inside(_standings, find.text('Ada')), findsOneWidget);
    expect(_inside(_standings, find.text('Guest 6')), findsNothing);
    expect(_inside(_standings, find.text('+6 more')), findsOneWidget);
  });

  testWidgets('teams answer as one and stand without their members', (
    tester,
  ) async {
    await _pump(
      tester,
      _game(
        others: 3,
        mode: const TeamMode(),
        teams: const {
          'x': Team(id: 'x', name: 'Foxes'),
          'y': Team(id: 'y', name: 'Owls'),
        },
        teamOf: (index) => index.isEven ? 'x' : 'y',
        status: RoundStatus.revealed,
        // Ada's team mate answered for the Foxes.
        answers: {'p1': _answer('p1', 'b'), 'p2': _answer('p2', 'a')},
        scores: ScoreState(
          byPlayer: const {'p2': 10},
          history: [_points('p2', 10)],
        ),
      ),
    );
    final rows = tester
        .widgetList<RevealedAnswerRow>(
          _inside(_answers, find.byType(RevealedAnswerRow)),
        )
        .toList();
    expect(rows.map((row) => row.name), ['Foxes', 'Owls']);
    expect(rows.first.own, isTrue);
    expect(find.text('+10  Foxes'), findsOneWidget);
    expect(_inside(_standings, find.text('Owls')), findsOneWidget);
    expect(_inside(_standings, find.text('Guest 1')), findsNothing);
  });

  testWidgets('no count where nobody types an answer', (tester) async {
    final send = await _pump(tester, _game(verbal: true));
    expect(find.byKey(_progress), findsNothing);
    await send(
      _game(
        question: const BuzzerQuestion(
          id: 'q',
          prompt: 'Who?',
          timeLimit: Duration.zero,
        ),
      ),
    );
    expect(find.byKey(_progress), findsNothing);
  });

  test('points of a question add up and leave out zeros', () {
    final scores = ScoreState(
      history: [
        _points('a', 10),
        _points('a', -3),
        _points('b', 5),
        _points('b', -5),
        _points('c', 7, questionId: 'other'),
      ],
    );
    expect(scores.pointsByPlayer('q'), {'a': 7});
  });
}
