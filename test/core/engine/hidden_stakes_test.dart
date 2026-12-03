/// Stakes of other teams stay hidden from guests (#81).
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/game_protocol_builder.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';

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
      },
      pokerStartingChips: 50,
    );
    for (final (id, team) in [('pa', 'a'), ('pb', 'b')]) {
      await send(PlayerJoinedEvent(Player(id: id, name: id, teamId: team)));
    }
    await send(const StartGameEvent());
    await send(const StartRoundEvent('q'));
    await send(
      const PlacePokerWagerEvent(playerId: 'pa', questionId: 'q', wager: 10),
    );
  });
  tearDown(() => engine.close());

  GameState host() => engine.state.game;
  GameState public() => guestSnapshotOf(host(), title: 'Quiz');
  GameState of(String playerId) => host().personalizedFor(public(), playerId);

  test('the default hides the stakes of other teams from everybody', () {
    expect(host().poker!.stakeVisibility, StakeVisibility.hostOnly);
    expect(host().poker!.wagers, {'a': 10});
    expect(host().poker!.chips['a'], 40);

    // TV and other teams: no stake, no balance it could be derived from.
    for (final guest in [public(), of('pb')]) {
      final poker = guest.poker!;
      expect(poker.wagers, isNot(contains('a')));
      expect(poker.chips['a'], 50);
      expect(poker.hasPlaced('a'), isTrue);
      expect(poker.hasPlaced('b'), isFalse);
      final json = jsonEncode(guest.toJson());
      expect(json, isNot(contains('"wagers":{"a"')));
      expect(json, isNot(contains('"a":40')));
    }
    // The own team sees its stake and balance.
    expect(of('pa').poker!.wagers, {'a': 10});
    expect(of('pa').poker!.chips['a'], 40);
  });

  test('"after closing" shows the stakes once betting is closed', () async {
    await send(const SetStakeVisibilityEvent(StakeVisibility.afterClose));
    expect(public().poker!.wagers, isEmpty);
    await send(const OpenPokerAnswersEvent());
    expect(public().poker!.wagers, {'a': 10});
    expect(public().poker!.chips['a'], 40);
  });

  test('"always" shows them right away', () async {
    await send(const SetStakeVisibilityEvent(StakeVisibility.always));
    expect(of('pb').poker!.wagers, {'a': 10});
  });

  test('the host reveals them for the question on stage', () async {
    await send(const RevealStakesEvent());
    expect(public().poker!.wagers, {'a': 10});
    expect(engine.state.notice, 'Einsätze aufgedeckt.');
  });

  test('stakes are public with the reveal of the question', () async {
    await send(
      const PlacePokerWagerEvent(playerId: 'pb', questionId: 'q', wager: 5),
    );
    await send(const OpenPokerAnswersEvent());
    expect(public().poker!.wagers, isEmpty);
    await send(const RevealRoundEvent());
    expect(public().poker!.wagers, isNotEmpty);
  });

  test('the next question hides the stakes again', () async {
    await send(const RevealStakesEvent());
    await send(const OpenPokerAnswersEvent());
    await send(const RevealRoundEvent());
    expect(host().poker!.stakesRevealed, isTrue);
    final restored = PokerState.fromJson(host().poker!.toJson());
    expect(restored, host().poker);
  });

  test('all stakes in counts hidden stakes', () async {
    await send(
      const PlacePokerWagerEvent(playerId: 'pb', questionId: 'q', wager: 0),
    );
    expect(public().poker!.allStakesIn(['a', 'b']), isTrue);
    expect(public().poker!.wagers, isEmpty);
  });
}
