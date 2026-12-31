/// "Wer war's?" in a Meme-Party: guessing the author while a meme is rated,
/// whom the vote waits for, the points and what guests may see.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/meme_party_rules.dart';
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

  /// Points of [id] for its right guesses.
  int guessed(String id) => game().scores.history
      .where((e) => e.playerId == id && e.questionId.startsWith('meme-guess'))
      .fold(0, (sum, e) => sum + e.points);

  Future<void> start({
    int players = 3,
    int rounds = 1,
    int vote = 20,
    bool plays = true,
    int points = 1,
  }) async {
    timers = ManualTimers();
    engine = QuizEngineBloc(
      meme: MemeState.start(
        MemeFormat(
          sets: const [MemeSetRef(id: 'set', versionId: 'v1', name: 'classic')],
          rounds: rounds,
          writeSeconds: 0,
          voteSeconds: vote,
        ),
        [
          for (var i = 0; i < 6; i++)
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
    if (plays) await send(SetMemeGuessEvent(plays: true, points: points));
  }

  /// Everybody hands in: the first meme is on stage.
  Future<void> toTheVote() async {
    await send(const StartMemeRoundEvent());
    for (final MapEntry(key: player, value: image)
        in meme().assignments.entries) {
      await send(
        SubmitMemeEvent(
          playerId: player,
          entry: MemeEntry(imageId: image, texts: [player]),
        ),
      );
    }
    expect(meme().phase, MemePhase.voting);
  }

  Future<void> rate(String voter, {MemeVote vote = MemeVote.neutral}) => send(
    RateMemeEvent(playerId: voter, votingIndex: meme().votingIndex, vote: vote),
  );

  Future<void> guess(String voter, String author, {int? index}) => send(
    GuessMemeAuthorEvent(
      playerId: voter,
      votingIndex: index ?? meme().votingIndex,
      authorId: author,
    ),
  );

  Future<void> next() => send(NextMemeEvent(votingIndex: meme().votingIndex));

  /// Plays the vote; [guesses] names whom a player takes for an author.
  Future<void> playVote(String Function(String voter, String author) guesses) =>
      Future(() async {
        while (meme().phase == MemePhase.voting) {
          final author = meme().currentAuthorId!;
          for (final voter in meme().assignments.keys) {
            if (voter == author || !game().players.containsKey(voter)) continue;
            await rate(voter);
            await guess(voter, guesses(voter, author));
          }
          await next();
        }
      });

  test('a right guess gives a point on top, a wrong one nothing', () async {
    await start();
    await toTheVote();
    // p1 knows everybody, p2 nobody, p3 has no idea.
    await playVote(
      (voter, author) => switch (voter) {
        'p1' => author,
        'p2' => author == 'p1' ? 'p3' : 'p1',
        _ => '',
      },
    );
    expect(meme().phase, MemePhase.roundResult);
    final byAuthor = {
      for (final result in meme().results) result.authorId: result,
    };
    expect(byAuthor['p1']!.guess, const MemeGuessResult(points: 1));
    expect(
      byAuthor['p2']!.guess,
      const MemeGuessResult(right: ['p1'], points: 1),
    );
    expect(byAuthor['p3']!.guess!.right, ['p1']);
    expect([guessed('p1'), guessed('p2'), guessed('p3')], [2, 0, 0]);
    // The points of the meme stay what the ratings gave.
    expect(score('p1'), byAuthor['p1']!.points + 2);
    expect(score('p2'), byAuthor['p2']!.points);
    expect(meme().history.single, meme().results);
  });

  test('the host sets the points, also none', () async {
    await start(rounds: 2, points: 5);
    await toTheVote();
    await playVote((_, author) => author);
    expect(guessed('p1'), 10);
    await send(const SetMemeGuessEvent(plays: true, points: 0));
    // The round played keeps what it gave.
    expect(meme().results.first.guess!.points, 5);
    await toTheVote();
    await playVote((_, author) => author);
    expect(guessed('p1'), 10);
    expect(meme().results.first.guess!.right, hasLength(2));
    await send(const SetMemeGuessEvent(plays: true, points: 1001));
    expect(meme().guessPoints, 0);
  });

  test('the next meme waits for ratings and guesses', () async {
    await start();
    await toTheVote();
    final author = meme().currentAuthorId!;
    final [a, b] = [
      for (final id in meme().assignments.keys)
        if (id != author) id,
    ];
    await rate(a);
    await rate(b);
    expect(meme().votesComplete, isFalse);
    expect(memeVoteWaitsFor(game(), meme()), [a, b]);
    await guess(a, author);
    // The other order works too, and "no idea" is an answer.
    await guess(b, '');
    expect(meme().votesComplete, isTrue);
    // A last change in the pause still counts.
    await guess(a, b);
    await guess(b, author);
    timers.advance(memeVotePause);
    await pumpEventQueue();
    expect(meme().votingIndex, 1);
    expect(meme().guesses[author], {a: b, b: author});
    // Too late.
    await guess(a, author, index: 0);
    expect(engine.state.notice, 'Dieser Tipp zählt nicht.');
    expect(meme().guesses[author]![a], b);
  });

  test('the clock ends it without the missing guesses', () async {
    await start();
    await toTheVote();
    timers.advance(const Duration(seconds: 20));
    await pumpEventQueue();
    expect(meme().votesComplete, isTrue);
    timers.advance(memeVotePause);
    await pumpEventQueue();
    expect(meme().votingIndex, 1);
  });

  test('guesses that do not count', () async {
    await start();
    await toTheVote();
    final author = meme().currentAuthorId!;
    final other = meme().assignments.keys.firstWhere((id) => id != author);
    await guess(author, other);
    await guess(other, other);
    await guess(other, 'nobody');
    await guess('nobody', author);
    await guess(other, author, index: 1);
    expect(meme().guesses, isEmpty);
    // Off: nothing to guess.
    await start(plays: false);
    await toTheVote();
    final on = meme().currentAuthorId!;
    await guess(meme().assignments.keys.firstWhere((id) => id != on), on);
    expect(meme().guesses, isEmpty);
    await playVote((_, author) => author);
    expect(meme().results.first.guess, isNull);
    expect(game().scores.history.any((e) => e.reason.contains('Wer')), isFalse);
  });

  test('with two players there is nothing to guess', () async {
    await start(players: 2);
    await toTheVote();
    expect(meme().guessesAuthors, isFalse);
    final author = meme().currentAuthorId!;
    await rate(author == 'p1' ? 'p2' : 'p1');
    expect(meme().votesComplete, isTrue);
  });

  test('the host changes it between two votes only', () async {
    await start(rounds: 2, plays: false);
    await toTheVote();
    await send(const SetMemeGuessEvent(plays: true, points: 1));
    expect(meme().playsGuess, isFalse);
    expect(engine.state.notice, 'Das Raten lässt sich gerade nicht ändern.');
    await playVote((_, author) => author);
    await send(const SetMemeGuessEvent(plays: true, points: 1));
    expect(meme().playsGuess, isTrue);
    await toTheVote();
    expect(meme().guessesAuthors, isTrue);
    await send(const SetMemeGuessEvent(plays: false, points: 1));
    expect(meme().playsGuess, isTrue);
    // A new party keeps the choice, not the guesses.
    await guess(
      meme().assignments.keys.firstWhere((id) => id != meme().currentAuthorId),
      '',
    );
    expect(meme().reset().playsGuess, isTrue);
    expect(meme().reset().guesses, isEmpty);
  });

  test('a removed player holds nobody up and gets no points', () async {
    await start(players: 4);
    await toTheVote();
    final author = meme().currentAuthorId!;
    final others = [
      for (final id in meme().assignments.keys)
        if (id != author) id,
    ];
    for (final voter in others) {
      await rate(voter);
    }
    await guess(others[0], author);
    await guess(others[1], author);
    await send(KickPlayerEvent(others[2]));
    expect(meme().votesComplete, isTrue);
    await send(KickPlayerEvent(others[1]));
    await playVote((_, author) => author);
    final result = meme().results.firstWhere((r) => r.authorId == author);
    expect(result.guess!.right, [others[0]]);
    expect(
      game().scores.history.where((e) => e.questionId == memeGuessScoreId(1)),
      everyElement(
        isA<ScoreEvent>().having(
          (e) => e.playerId,
          'player',
          isIn(game().players.keys),
        ),
      ),
    );
    expect(game().scores.byPlayer.keys, everyElement(isIn(game().players)));
  });

  test('without a clock the autopilot waits for the guesses', () async {
    await start();
    await send(const SetMemeManualVotingEvent(true));
    await toTheVote();
    final author = meme().currentAuthorId!;
    final voters = meme().assignments.keys.where((id) => id != author).toList();
    for (final voter in voters) {
      await rate(voter);
    }
    expect(autopilotWaitsFor(game()), 2);
    expect(nextAutopilotStep(game(), timers.nowMicros), isNull);
    for (final voter in voters) {
      await guess(voter, '');
    }
    expect(autopilotWaitsFor(game()), 0);
    expect(
      nextAutopilotStep(game(), timers.nowMicros)!.event,
      const NextMemeEvent(votingIndex: 0),
    );
  });

  test('guests see who guessed, a player the own guess, nobody the author '
      'before the result', () async {
    await start(points: 3);
    await toTheVote();
    final author = meme().currentAuthorId!;
    final [a, b] = [
      for (final id in meme().assignments.keys)
        if (id != author) id,
    ];
    await guess(a, author);
    await guess(b, a);
    final tv = meme().forGuests();
    expect(tv.guessesAuthors, isTrue);
    expect(tv.guessPoints, 3);
    expect(tv.guesses, {
      '0': {a: '', b: ''},
    });
    expect(meme().personalizedFor(a).guesses, {
      '0': {a: author, b: ''},
    });
    expect(meme().personalizedFor(author).guesses, tv.guesses);
    MemeState decoded(MemeState state) => MemeState.fromJson(
      jsonDecode(jsonEncode(state.toJson())) as Map<String, Object?>,
    );
    for (final state in [meme(), tv, meme().personalizedFor(a)]) {
      expect(decoded(state), state);
    }
    await next();
    // Not even the guess on a meme that is gone, until the round is settled.
    expect(meme().personalizedFor(a).guesses, {'1': const <String, String>{}});
    await playVote((_, author) => author);
    final result = meme()
        .forGuests()
        .results
        .firstWhere((r) => r.authorId == author)
        .guess;
    expect(result, MemeGuessResult(right: [a], points: 3));
    expect(decoded(meme()), meme());
  });

  test('a merged player keeps guesses and what was guessed right', () async {
    MemeResult result(String author, List<String> right) => MemeResult(
      authorId: author,
      entry: MemeEntry(imageId: 'i', authorId: author),
      guess: MemeGuessResult(right: right, points: 1),
    );
    final state = MemeState(
      sets: const [],
      templates: const {},
      phase: MemePhase.voting,
      playsGuess: true,
      assignments: const {'old': 'i', 'b': 'j', 'c': 'k'},
      votingOrder: const ['old', 'b', 'c'],
      guesses: const {
        'old': {'b': 'old', 'c': 'b'},
        'b': {'old': 'c', 'c': 'old'},
      },
      history: [
        [
          result('old', ['b', 'new']),
          result('b', ['old', 'c']),
        ],
      ],
    ).withPlayerMerged('old', 'new');
    expect(state.guesses, {
      'new': {'b': 'new', 'c': 'b'},
      'b': {'new': 'c', 'c': 'new'},
    });
    expect(state.history.single[0].authorId, 'new');
    // Nobody guesses the own meme.
    expect(state.history.single[0].guess!.right, ['b']);
    expect(state.history.single[1].guess!.right, ['new', 'c']);
  });
}
