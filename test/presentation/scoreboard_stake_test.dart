/// The standings show every team's stake next to its chips (#82).
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/game_protocol_builder.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/common/scoreboard_view.dart';
import 'package:quizmo/presentation/spectator/tv_standings.dart';

void main() {
  late QuizEngineBloc engine;

  Future<void> send(QuizEngineEvent event) async {
    engine.add(event);
    await pumpEventQueue();
  }

  setUp(() async {
    engine = QuizEngineBloc(
      questionBank: const [
        TrueFalseQuestion(id: 'q', prompt: 'True?', correctAnswer: true),
      ],
      teams: const {
        'a': Team(id: 'a', name: 'A'),
        'b': Team(id: 'b', name: 'B'),
        'c': Team(id: 'c', name: 'C'),
      },
      pokerStartingChips: 50,
    );
    for (final (id, team) in [('pa', 'a'), ('pb', 'b'), ('pc', 'c')]) {
      await send(PlayerJoinedEvent(Player(id: id, name: id, teamId: team)));
    }
    await send(const StartGameEvent());
  });
  tearDown(() => engine.close());

  GameState host() => engine.state.game;
  GameState guestOf(String playerId) =>
      host().personalizedFor(guestSnapshotOf(host(), title: 'Quiz'), playerId);

  Future<String> line(WidgetTester tester, GameState game, String team) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ScoreboardView(game: game)),
      ),
    );
    final row = find.byKey(ValueKey('score-$team'));
    return tester
        .widgetList<Text>(find.descendant(of: row, matching: find.byType(Text)))
        .map((text) => text.data ?? '')
        .join(' | ');
  }

  testWidgets('not placed, hidden, visible and resolved stakes', (
    tester,
  ) async {
    Future<void> send(QuizEngineEvent event) => tester.runAsync(() async {
      engine.add(event);
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    expect(await line(tester, host(), 'a'), isNot(contains('Einsatz')));
    await send(const StartRoundEvent('q'));
    expect(await line(tester, guestOf('pb'), 'a'), contains('setzt noch'));

    await send(
      const PlacePokerWagerEvent(playerId: 'pa', questionId: 'q', wager: 10),
    );
    await send(
      const PlacePokerWagerEvent(playerId: 'pc', questionId: 'q', wager: 0),
    );
    // Hidden from other teams, visible to the own team and the host.
    expect(await line(tester, guestOf('pb'), 'a'), contains('Einsatz gesetzt'));
    expect(await line(tester, guestOf('pb'), 'a'), isNot(contains('10')));
    expect(await line(tester, guestOf('pa'), 'a'), contains('Einsatz 10'));
    expect(await line(tester, host(), 'a'), contains('Einsatz 10'));
    expect(await line(tester, host(), 'c'), contains('setzt aus'));

    await send(const OpenPokerAnswersEvent());
    await send(
      const SubmitAnswerEvent(
        TrueFalseAnswer(
          playerId: 'pa',
          questionId: 'q',
          clientTimestampMicros: 0,
          clockOffsetMicros: 0,
          value: true,
        ),
      ),
    );
    await send(const RevealRoundEvent());
    // Resolved: everybody sees stake and result.
    expect(
      await line(tester, guestOf('pb'), 'a'),
      contains('Einsatz 10 · +10'),
    );
    expect(await line(tester, guestOf('pb'), 'c'), contains('setzt aus'));
  });

  test('the TV shows the public view of the stake', () async {
    await send(const StartRoundEvent('q'));
    await send(
      const PlacePokerWagerEvent(playerId: 'pa', questionId: 'q', wager: 10),
    );
    final tv = buildTvStandings(guestSnapshotOf(host(), title: 'Quiz'));
    final a = tv.entries.firstWhere((entry) => entry.id == 'a');
    expect(a.stake, isA<StakeHidden>());
    expect(a.points, 50);
    // Rankings follow the chips, not the stake.
    expect(tv.entries.map((e) => e.points).toSet(), {50});
  });
}
