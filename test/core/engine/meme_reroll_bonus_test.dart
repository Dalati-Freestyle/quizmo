/// The bonus for drawing seldom in a Meme-Party: what is left of it after a
/// new template, when it is given, and what guests may see.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';

import '../../support/manual_timers.dart';

void main() {
  late QuizEngineBloc engine;
  late ManualTimers timers;

  Future<void> send(QuizEngineEvent event) async {
    engine.add(event);
    await pumpEventQueue();
  }

  GameState game() => engine.state.game;
  MemeState meme() => game().meme!;
  int score(String id) => game().scores.scoreOf(id);
  MemeResult result(String id) =>
      meme().results.singleWhere((result) => result.authorId == id);

  /// The bonuses booked so far, per player.
  Map<String, int> booked() {
    final points = <String, int>{};
    for (final entry in game().scores.history) {
      if (!entry.questionId.startsWith('meme-bonus-')) continue;
      points.update(
        entry.playerId,
        (sum) => sum + entry.points,
        ifAbsent: () => entry.points,
      );
    }
    return points;
  }

  Future<void> start({
    int players = 3,
    int rounds = 1,
    int rerolls = 5,
    bool plays = true,
    int points = MemeRerollBonus.defaultPoints,
  }) async {
    timers = ManualTimers();
    engine = QuizEngineBloc(
      meme: MemeState.start(
        MemeFormat(
          sets: const [MemeSetRef(id: 'set', versionId: 'v1', name: 'classic')],
          rounds: rounds,
          rerolls: rerolls,
          writeSeconds: 0,
        ),
        [
          for (var i = 0; i < 40; i++)
            MemeImage(
              asset: MediaAsset(
                id: '$i'.padRight(64, '0'),
                mimeType: 'image/png',
              ),
            ),
        ],
      ),
      random: math.Random(4),
      now: () => timers.nowMicros,
      createTimer: timers.create,
    );
    addTearDown(engine.close);
    for (var i = 1; i <= players; i++) {
      await send(PlayerJoinedEvent(Player(id: 'p$i', name: 'P$i')));
    }
    if (plays) await send(SetMemeRerollBonusEvent(plays: true, points: points));
  }

  /// A round up to the vote; [draws] says how often somebody draws again.
  Future<void> toTheVote([Map<String, int> draws = const {}]) async {
    await send(const StartMemeRoundEvent());
    for (final MapEntry(key: player, value: times) in draws.entries) {
      for (var i = 0; i < times; i++) {
        await send(RerollMemeEvent(player));
      }
    }
    for (final MapEntry(key: player, value: image)
        in meme().assignments.entries.toList()) {
      await send(
        SubmitMemeEvent(
          playerId: player,
          entry: MemeEntry(imageId: image, texts: [player]),
        ),
      );
    }
    expect(meme().phase, MemePhase.voting);
  }

  /// Everybody rates every meme with what [votes] says for its author.
  Future<void> playVote({
    Map<String, MemeVote> votes = const {},
    MemeVote other = MemeVote.like,
    String? buddyFor,
  }) async {
    while (meme().phase == MemePhase.voting) {
      final author = meme().currentAuthorId!;
      for (final voter in meme().assignments.keys) {
        if (voter == author || !game().players.containsKey(voter)) continue;
        await send(
          RateMemeEvent(
            playerId: voter,
            votingIndex: meme().votingIndex,
            vote: votes[author] ?? other,
            buddy: author == buddyFor,
          ),
        );
      }
      await send(NextMemeEvent(votingIndex: meme().votingIndex));
    }
    expect(meme().phase, MemePhase.roundResult);
  }

  test('half of it is left after one new template, nothing after two', () {
    int left(int rerolls, int full) =>
        MemeRerollBonus.pointsFor(rerolls, full: full);
    expect([for (var i = 0; i < 4; i++) left(i, 2)], [2, 1, 0, 0]);
    expect([for (var i = 0; i < 4; i++) left(i, 5)], [5, 2, 0, 0]);
    // Points are whole: half of one is nothing.
    expect(left(1, 1), 0);
  });

  test('whoever draws seldom gets it on top of the meme', () async {
    await start();
    await toTheVote({'p2': 1, 'p3': 2});
    expect(
      [for (final id in game().players.keys) meme().rerollBonusOf(id)],
      [2, 1, 0],
    );
    await playVote();
    expect(
      result('p1').rerollBonus,
      const MemeRerollBonus(rerolls: 0, points: 2),
    );
    expect(
      result('p2').rerollBonus,
      const MemeRerollBonus(rerolls: 1, points: 1),
    );
    expect(result('p3').rerollBonus, isNull);
    expect(booked(), {'p1': 2, 'p2': 1});
    // The points of the meme stay what the ratings gave.
    expect(result('p1').points, result('p3').points);
    expect(score('p1'), result('p1').points + 2);
    expect(score('p2'), result('p2').points + 1);
    expect(score('p3'), result('p3').points);
    expect(meme().history.single, meme().results);
  });

  test('nobody likes the meme: no bonus', () async {
    await start();
    await toTheVote();
    await playVote(votes: {'p1': MemeVote.neutral, 'p2': MemeVote.dislike});
    expect(booked(), {'p3': 2});
  });

  test('a Meme Buddy is a like', () async {
    await start();
    await toTheVote();
    await playVote(other: MemeVote.neutral, buddyFor: 'p2');
    expect(result('p2').likes, 0);
    expect(result('p2').buddies, 2);
    expect(booked(), {'p2': 2});
  });

  test('every round starts with the whole bonus', () async {
    await start(rounds: 2, points: 10);
    await toTheVote({'p1': 3});
    await playVote();
    expect(booked(), {'p2': 10, 'p3': 10});
    await toTheVote({'p2': 1});
    expect(meme().rerollBonusOf('p1'), 10);
    await playVote();
    expect(booked(), {'p1': 10, 'p2': 15, 'p3': 20});
  });

  test('off, or without rerolls, there is nothing to reward', () async {
    await start(plays: false);
    expect(meme().playsRerollBonus, isFalse);
    await toTheVote();
    await playVote();
    expect(booked(), isEmpty);
    expect(result('p1').rerollBonus, isNull);

    await start(rerolls: 0);
    await toTheVote();
    expect(meme().rerollBonusOf('p1'), 0);
    await playVote();
    expect(booked(), isEmpty);
  });

  test('the host changes it between two rounds only', () async {
    await start(rounds: 2, plays: false);
    const on = SetMemeRerollBonusEvent(plays: true, points: 4);
    await send(const StartMemeRoundEvent());
    await send(on);
    expect(meme().playsRerollBonus, isFalse);
    expect(engine.state.notice, 'Der Bonus lässt sich gerade nicht ändern.');
    for (final MapEntry(key: player, value: image)
        in meme().assignments.entries.toList()) {
      await send(
        SubmitMemeEvent(
          playerId: player,
          entry: MemeEntry(imageId: image, texts: const ['x']),
        ),
      );
    }
    await send(on);
    expect(meme().playsRerollBonus, isFalse);
    await playVote();
    await send(on);
    expect(meme().playsRerollBonus, isTrue);
    expect(meme().rerollBonusPoints, 4);
    // The round that is over keeps what it gave.
    expect(booked(), isEmpty);
    for (final points in [0, -1, 1001]) {
      await send(SetMemeRerollBonusEvent(plays: true, points: points));
      expect(engine.state.notice, 'Bonus fürs erste Bild: 1 bis 1000 Punkte.');
      expect(meme().rerollBonusPoints, 4);
    }
    // A new party keeps the choice.
    expect(meme().reset().playsRerollBonus, isTrue);
    expect(meme().reset().rerollBonusPoints, 4);
  });

  test('whom the host removed gets nothing', () async {
    await start(players: 4);
    await toTheVote();
    await send(const KickPlayerEvent('p4'));
    await playVote();
    expect(booked().keys, unorderedEquals(['p1', 'p2', 'p3']));
  });

  test('how often others drew stays theirs until the result', () async {
    await start();
    await toTheVote({'p2': 1});
    final seen = meme().personalizedFor('p1');
    expect(seen.playsRerollBonus, isTrue);
    expect(seen.rerollBonusPoints, 2);
    expect(seen.rerollsUsed, isNot(contains('p2')));
    expect(meme().personalizedFor('p2').rerollBonusOf('p2'), 1);
    expect(meme().forGuests().rerollsUsed, isEmpty);
    await playVote();
    expect(
      meme().personalizedFor('p1').results,
      contains(
        isA<MemeResult>()
            .having((r) => r.authorId, 'author', 'p2')
            .having((r) => r.rerollBonus?.rerolls, 'rerolls', 1),
      ),
    );
  });

  test('it survives saving, and an old game has none', () async {
    await start(points: 6);
    await toTheVote({'p2': 1});
    await playVote();
    final json = jsonDecode(jsonEncode(meme().toJson())) as JsonMap;
    expect(MemeState.fromJson(json), meme());
    json
      ..remove('playsRerollBonus')
      ..remove('rerollBonusPoints');
    final old = MemeState.fromJson(json);
    expect(old.playsRerollBonus, isFalse);
    expect(old.rerollBonusPoints, MemeRerollBonus.defaultPoints);
    // A party without it says nothing about it.
    await start(plays: false);
    expect(meme().toJson().keys, isNot(contains('playsRerollBonus')));
    expect(meme().toJson().keys, isNot(contains('rerollBonusPoints')));
  });
}
