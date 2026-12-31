/// The finale of a Meme-Party (#245): who gets in, the show, one favourite
/// each, the "Meme des Abends", its points and what guests may see.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/quiz_awards.dart';
import 'package:quizmo/core/engine/meme_party_rules.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';

import '../../support/manual_timers.dart';

MemeImage _template(String id) => MemeImage(
  asset: MediaAsset(id: id.padRight(64, '0'), mimeType: 'image/png'),
);

const _set = MemeSetRef(id: 'set', versionId: 'v1', name: 'classic');

MemeResult _result(
  String author, {
  int likes = 0,
  int dislikes = 0,
  int buddies = 0,
  String text = 'x',
}) => MemeResult(
  authorId: author,
  entry: MemeEntry(imageId: 'img', texts: [text]),
  likes: likes,
  dislikes: dislikes,
  buddies: buddies,
);

void main() {
  group('who gets in', () {
    List<MemeFinalist> pick(
      List<List<MemeResult>> history, [
      List<String> players = const ['a', 'b'],
    ]) => memeFinalists(
      MemeState(sets: const [], templates: const {}, history: history),
      players,
    );

    test('one meme per player: the most likes minus dislikes', () {
      expect(
        pick([
          [_result('a', likes: 3, dislikes: 2), _result('b', likes: 1)],
          [_result('a', likes: 2), _result('b', dislikes: 1)],
        ]),
        const [
          MemeFinalist(round: 2, authorId: 'a'),
          MemeFinalist(round: 1, authorId: 'b'),
        ],
      );
    });

    test('a tie: more likes first, then the newer meme', () {
      expect(
        pick([
          [_result('a', likes: 3, dislikes: 2), _result('b', likes: 1)],
          [_result('a', likes: 1), _result('b', likes: 1)],
        ]),
        const [
          MemeFinalist(round: 1, authorId: 'a'),
          MemeFinalist(round: 2, authorId: 'b'),
        ],
      );
    });

    test('Meme Buddys change nothing', () {
      expect(
        pick(
          [
            [_result('a', likes: 1, buddies: 5)],
            [_result('a', likes: 2)],
          ],
          ['a'],
        ),
        const [MemeFinalist(round: 2, authorId: 'a')],
      );
    });

    test('nobody without a meme of their own, nobody who left', () {
      expect(
        pick(
          [
            [
              _result('a', text: ''),
              _result('b', likes: 1),
              _result('gone', likes: 9),
            ],
          ],
          ['a', 'b', 'late'],
        ),
        const [MemeFinalist(round: 1, authorId: 'b')],
      );
    });

    test('a big room sees every meme shorter', () {
      expect(MemeFinale.showSeconds(0), 8);
      expect(MemeFinale.showSeconds(5), 8);
      expect(MemeFinale.showSeconds(30), 4);
      expect(MemeFinale.showSeconds(200), 3);
    });
  });

  late QuizEngineBloc engine;
  late ManualTimers timers;

  Future<void> send(QuizEngineEvent event) async {
    engine.add(event);
    await pumpEventQueue();
  }

  Future<void> pass(Duration duration) async {
    timers.advance(duration);
    await pumpEventQueue();
  }

  MemeState meme() => engine.state.game.meme!;
  Map<String, int> scores() => engine.state.game.scores.byPlayer;

  Future<void> start({int players = 3, int rounds = 1, int vote = 20}) async {
    timers = ManualTimers();
    engine = QuizEngineBloc(
      meme: MemeState.start(
        MemeFormat(
          sets: const [_set],
          rounds: rounds,
          writeSeconds: 0,
          voteSeconds: vote,
        ),
        [for (var i = 0; i < 6; i++) _template('$i')],
      ),
      random: math.Random(4),
      now: () => timers.nowMicros,
      createTimer: timers.create,
    );
    addTearDown(engine.close);
    for (var i = 1; i <= players; i++) {
      await send(PlayerJoinedEvent(Player(id: 'p$i', name: 'P$i')));
    }
  }

  /// Plays a round; everybody likes the memes of [liked] and nothing else.
  Future<void> playRound({Set<String> liked = const {'p1'}}) async {
    await send(const StartMemeRoundEvent());
    for (final MapEntry(key: player, value: image)
        in meme().assignments.entries) {
      await send(
        SubmitMemeEvent(
          playerId: player,
          entry: MemeEntry(imageId: image, texts: ['${meme().round} $player']),
        ),
      );
    }
    while (meme().phase == MemePhase.voting) {
      final author = meme().currentAuthorId!;
      for (final voter in meme().assignments.keys) {
        if (voter == author) continue;
        await send(
          RateMemeEvent(
            playerId: voter,
            votingIndex: meme().votingIndex,
            vote: liked.contains(author) ? MemeVote.like : MemeVote.neutral,
          ),
        );
      }
      await send(NextMemeEvent(votingIndex: meme().votingIndex));
    }
    expect(meme().phase, MemePhase.roundResult);
  }

  Future<void> choose({int points = 0}) =>
      send(SetMemeFinaleEvent(plays: true, points: points));

  Future<void> vote(String voter, String author) =>
      send(VoteMemeFinaleEvent(playerId: voter, authorId: author));

  /// Starts the finale and goes on to its vote.
  Future<void> toTheVote() async {
    await send(const StartMemeRoundEvent());
    expect(meme().phase, MemePhase.finaleShow);
    while (meme().phase == MemePhase.finaleShow) {
      await send(NextMemeFinaleEvent(step: meme().finale!.step));
    }
    expect(meme().phase, MemePhase.finaleVote);
  }

  test('without it the party ends after its last round as before', () async {
    await start();
    await playRound();
    await send(const StartMemeRoundEvent());
    expect(meme().phase, MemePhase.finished);
    expect(meme().finale, isNull);
    expect(memeAward(engine.state.game), isA<TopMemeAward>());
  });

  test('show, vote and the Meme des Abends, for the title alone', () async {
    await start(rounds: 2);
    await choose();
    await playRound(liked: {'p1', 'p2'});
    // Rounds are left: no finale yet.
    expect(memeFinaleAhead(engine.state.game), isEmpty);
    await playRound(liked: {'p3'});
    expect(memeFinaleAhead(engine.state.game), hasLength(3));
    final before = {...scores()};

    await send(const StartMemeRoundEvent());
    expect(meme().phase, MemePhase.finaleShow);
    expect(
      meme().finale!.memes,
      unorderedEquals(const [
        MemeFinalist(round: 1, authorId: 'p1'),
        MemeFinalist(round: 1, authorId: 'p2'),
        MemeFinalist(round: 2, authorId: 'p3'),
      ]),
    );
    // The memes pass by on their own.
    for (var step = 0; step < 3; step++) {
      expect(meme().phase, MemePhase.finaleShow);
      expect(meme().finale!.step, step);
      final onStage = meme().finaleMemeOnStage!;
      expect(onStage.authorId, meme().finale!.memes[step].authorId);
      expect(meme().phaseSeconds, 8);
      await pass(const Duration(seconds: 8));
    }
    expect(meme().phase, MemePhase.finaleVote);
    // Twice the time of a rating, there are several memes to look at.
    expect(meme().phaseSeconds, 40);

    // Not the own meme, not one that is not in the finale.
    await vote('p1', 'p1');
    expect(engine.state.notice, 'Diese Stimme zählt nicht.');
    await vote('p1', 'nobody');
    await vote('stranger', 'p1');
    expect(meme().finale!.votes, isEmpty);

    await vote('p1', 'p2');
    // One vote each: a new choice replaces the old one.
    await vote('p1', 'p3');
    await vote('p2', 'p3');
    expect(meme().votesComplete, isFalse);
    await vote('p3', 'p1');
    expect(meme().votesComplete, isTrue);
    await pass(memeVotePause);
    expect(meme().phase, MemePhase.finaleResult);
    expect(meme().finale!.tally, {'p1': 1, 'p2': 0, 'p3': 2});
    expect(meme().finale!.winners, ['p3']);
    final results = meme().finaleResults;
    expect(
      [for (final r in results) (r.authorId, r.points)],
      [('p3', 2), ('p1', 1), ('p2', 0)],
    );
    expect(results.first.entry.texts, ['2 p3']);
    expect(scores(), before);

    // Rounds added meanwhile do not bring the party back.
    await send(const SetMemeRoundSettingsEvent(rounds: 5));
    await send(const StartMemeRoundEvent());
    expect(meme().phase, MemePhase.finished);
    expect(engine.state.game.isOver, isTrue);
    final award = memeAward(engine.state.game)! as MemeFinaleAward;
    expect(award.winners.single.name, 'P3');
    expect(award.votes, 2);
    expect(Award.fromJson(award.toJson()), award);
  });

  test('with points every winner gets them', () async {
    await start(players: 4);
    await choose(points: 10);
    await playRound();
    final before = {...scores()};
    await toTheVote();
    await vote('p1', 'p2');
    await vote('p2', 'p1');
    await vote('p3', 'p2');
    await vote('p4', 'p1');
    await pass(memeVotePause);
    expect(meme().finale!.winners.toSet(), {'p1', 'p2'});
    expect(scores()['p1'], before['p1']! + 10);
    expect(scores()['p2'], before['p2']! + 10);
    expect(scores()['p3'], before['p3']);
    expect(meme().finale!.points, 10);
  });

  test('nobody votes: nobody wins', () async {
    await start();
    await choose(points: 10);
    await playRound();
    final before = {...scores()};
    await toTheVote();
    await pass(const Duration(seconds: 40));
    await pass(memeVotePause);
    expect(meme().phase, MemePhase.finaleResult);
    expect(meme().finale!.winners, isEmpty);
    expect(scores(), before);
    expect(memeAward(engine.state.game), isA<TopMemeAward>());
  });

  test('there has to be a choice', () async {
    await start(players: 2);
    await choose();
    await playRound();
    // Each could only pick the other.
    expect(memeFinaleAhead(engine.state.game), isEmpty);
    // Somebody who came late has no meme, but a choice.
    await send(const PlayerJoinedEvent(Player(id: 'late', name: 'Late')));
    expect(memeFinaleAhead(engine.state.game), hasLength(2));
    await toTheVote();
    await vote('p1', 'p2');
    await vote('p2', 'p1');
    expect(meme().votesComplete, isFalse);
    await vote('late', 'p2');
    await pass(memeVotePause);
    expect(meme().finale!.winners, ['p2']);
  });

  test('two players alone: the party ends without a finale', () async {
    await start(players: 2);
    await choose();
    await playRound();
    await send(const StartMemeRoundEvent());
    expect(meme().phase, MemePhase.finished);
  });

  test('without time limits only the vote waits', () async {
    await start();
    await choose();
    await send(const SetMemeNoTimeLimitsEvent(true));
    await playRound();
    await send(const StartMemeRoundEvent());
    expect(meme().deadlineMicros, isNotNull);
    await pass(const Duration(seconds: 8));
    await pass(const Duration(seconds: 8));
    await pass(const Duration(seconds: 8));
    expect(meme().phase, MemePhase.finaleVote);
    expect(meme().deadlineMicros, isNull);
    // "Zeit pro Bewertung" 0 means the same for the vote.
    await send(const SetMemeNoTimeLimitsEvent(false));
    expect(meme().phaseSeconds, 40);
    await send(const SetMemeRoundSettingsEvent(voteSeconds: 0));
    expect(meme().deadlineMicros, isNull);
  });

  test('rating without a clock: the host or the autopilot moves on', () async {
    await start();
    await choose();
    await send(const StartGameEvent());
    await playRound();
    await send(const SetMemeManualVotingEvent(true));
    AutopilotStep? next() => nextAutopilotStep(
      engine.state.game,
      timers.nowMicros,
      settings: const AutopilotSettings(),
    );
    expect(next()!.label, 'Finale startet');
    await send(const StartMemeRoundEvent());
    expect(meme().deadlineMicros, isNull);
    await pass(const Duration(seconds: 3));
    expect(next()!.event, const NextMemeFinaleEvent(step: 0));
    expect(next()!.delay, const Duration(seconds: 5));
    await send(const NextMemeFinaleEvent(step: 0));
    // A second press for the same meme does not skip the next one.
    await send(const NextMemeFinaleEvent(step: 0));
    expect(meme().finale!.step, 1);
    await send(const NextMemeFinaleEvent());
    await send(const NextMemeFinaleEvent());
    expect(meme().phase, MemePhase.finaleVote);
    expect(next(), isNull);
    expect(autopilotWaitsFor(engine.state.game), 3);
    await vote('p1', 'p2');
    await vote('p2', 'p1');
    await vote('p3', 'p2');
    expect(autopilotWaitsFor(engine.state.game), 0);
    expect(meme().deadlineMicros, isNull);
    expect(next()!.event, const NextMemeFinaleEvent(step: 3));
    await send(next()!.event);
    expect(meme().phase, MemePhase.finaleResult);
    expect(next()!.event, const StartMemeRoundEvent());
    // Switching the clock back on starts it for the phase on stage only.
    await send(const SetMemeManualVotingEvent(false));
    expect(meme().deadlineMicros, isNull);
  });

  test('somebody who is removed holds nobody up', () async {
    await start(players: 4);
    await choose(points: 5);
    await playRound();
    await toTheVote();
    await vote('p1', 'p4');
    await vote('p2', 'p4');
    await vote('p3', 'p1');
    expect(meme().votesComplete, isFalse);
    await send(const KickPlayerEvent('p4'));
    // Their meme is gone, whoever picked it picks again.
    expect(meme().finale!.memes, hasLength(3));
    expect(meme().finale!.votes, {'p3': 'p1'});
    expect(memeFinaleWaitsFor(engine.state.game, meme()), ['p1', 'p2']);
    await vote('p1', 'p2');
    await vote('p2', 'p1');
    expect(meme().votesComplete, isTrue);
    await pass(memeVotePause);
    expect(meme().finale!.winners, ['p1']);
  });

  test('the vote ends when only the removed player was missing', () async {
    await start(players: 4);
    await choose();
    await playRound();
    await toTheVote();
    await vote('p1', 'p2');
    await vote('p2', 'p1');
    await vote('p3', 'p1');
    await send(const KickPlayerEvent('p4'));
    expect(meme().votesComplete, isTrue);
    // Nobody left to pick from: nobody is waited for.
    await start(players: 3);
    await choose();
    await playRound();
    await toTheVote();
    await send(const KickPlayerEvent('p2'));
    await send(const KickPlayerEvent('p3'));
    expect(meme().votesComplete, isTrue);
    await pass(memeVotePause);
    expect(meme().phase, MemePhase.finaleResult);
    expect(meme().finale!.winners, isEmpty);
  });

  test('a player removed during the show', () async {
    await start(players: 4);
    await choose();
    await playRound();
    await send(const StartMemeRoundEvent());
    await send(const NextMemeFinaleEvent());
    final order = [for (final other in meme().finale!.memes) other.authorId];
    await pass(const Duration(seconds: 3));
    final deadline = meme().deadlineMicros;
    // Shown already: the meme on stage stays with its clock.
    await send(KickPlayerEvent(order[0]));
    expect(meme().finaleMemeOnStage!.authorId, order[1]);
    expect(meme().deadlineMicros, deadline);
    // The one on stage: the next one takes its place, with a clock of its own.
    await send(KickPlayerEvent(order[1]));
    expect(meme().finaleMemeOnStage!.authorId, order[2]);
    expect(meme().deadlineMicros, greaterThan(deadline!));
    await send(const NextMemeFinaleEvent());
    // The last one on stage: the vote is next.
    await send(KickPlayerEvent(order[3]));
    expect(meme().phase, MemePhase.finaleVote);
  });

  test('guests see who voted, and their own choice only', () async {
    await start();
    await choose();
    await playRound();
    await toTheVote();
    await vote('p1', 'p2');
    await vote('p2', 'p1');
    final tv = meme().forGuests();
    expect(tv.finale!.votes, {'p1': '', 'p2': ''});
    expect(tv.finaleMemes, hasLength(3));
    for (final result in tv.finaleMemes) {
      expect(tv.templates, contains(result.entry.imageId));
    }
    expect(meme().personalizedFor('p1').finale!.votes, {'p1': 'p2', 'p2': ''});
    expect(meme().personalizedFor('p3').finale!.votes, {'p1': '', 'p2': ''});
    MemeState decoded(MemeState state) => MemeState.fromJson(
      jsonDecode(jsonEncode(state.toJson())) as Map<String, Object?>,
    );
    expect(decoded(meme()), meme());
    expect(decoded(tv), tv);
    await vote('p3', 'p1');
    await pass(memeVotePause);
    expect(meme().forGuests().finale!.tally, {'p1': 2, 'p2': 1, 'p3': 0});
    expect(decoded(meme()), meme());
  });

  test('the choice of the host: only before it starts', () async {
    await start();
    await send(const SetMemeFinaleEvent(plays: true, points: 5000));
    expect(meme().playsFinale, isFalse);
    expect(engine.state.notice, 'Punkte im Finale: 0 bis 1000.');
    await choose(points: 7);
    // A new start keeps it, like every other host setting.
    expect(meme().reset().playsFinale, isTrue);
    expect(meme().reset().finalePoints, 7);
    await playRound();
    await send(const StartMemeRoundEvent());
    await send(const SetMemeFinaleEvent(plays: false, points: 0));
    expect(meme().playsFinale, isTrue);
    expect(engine.state.notice, 'Das Finale lässt sich nicht mehr ändern.');
  });

  test('a party ended early has no Meme des Abends', () async {
    await start();
    await choose();
    await playRound();
    await toTheVote();
    await vote('p1', 'p2');
    expect(meme().cancelled().finale, isNull);
    expect(meme().cancelled().phase, MemePhase.finished);
    await vote('p2', 'p1');
    await vote('p3', 'p1');
    await pass(memeVotePause);
    expect(meme().cancelled().finale!.winners, ['p1']);
  });

  test('two players merged by the host share one meme', () {
    const finale = MemeFinale(
      memes: [
        MemeFinalist(round: 1, authorId: 'a'),
        MemeFinalist(round: 2, authorId: 'b'),
        MemeFinalist(round: 1, authorId: 'c'),
      ],
      step: 2,
      votes: {'a': 'c', 'c': 'a', 'd': 'b'},
    );
    final merged = finale.withPlayerMerged('a', 'b');
    expect(merged.memes, const [
      MemeFinalist(round: 2, authorId: 'b'),
      MemeFinalist(round: 1, authorId: 'c'),
    ]);
    expect(merged.step, 1);
    expect(merged.votes, {'b': 'c', 'c': 'b', 'd': 'b'});
    // One voted for the other: that would be the own meme now.
    expect(finale.withPlayerMerged('a', 'c').votes, {'d': 'b'});
    expect(
      finale
          .copyWith(tally: {'a': 1, 'b': 1, 'c': 1})
          .withPlayerMerged('a', 'b')
          .winners,
      ['b'],
    );
    expect(
      finale.withPlayerMerged('a', 'new').memes.first,
      const MemeFinalist(round: 1, authorId: 'new'),
    );
  });

  test('the TV plays the sounds of the party', () async {
    await start();
    await choose();
    await playRound();
    MemeSting? step(GameState before) =>
        memeSting(before, engine.state.game)?.$2;
    var before = engine.state.game;
    await send(const StartMemeRoundEvent());
    expect(step(before), MemeSting.arrive);
    before = engine.state.game;
    await send(const NextMemeFinaleEvent());
    expect(step(before), MemeSting.arrive);
    await send(const NextMemeFinaleEvent());
    before = engine.state.game;
    await send(const NextMemeFinaleEvent());
    expect(step(before), isNull);
    before = engine.state.game;
    await vote('p1', 'p2');
    expect(step(before), MemeSting.vote);
    before = engine.state.game;
    await send(const NextMemeFinaleEvent());
    expect(step(before), MemeSting.win);
  });
}
