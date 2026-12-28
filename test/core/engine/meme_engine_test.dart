/// Meme-Party engine (#116): rounds, rerolls, drafts, the vote, Meme Buddy,
/// time limits, readiness and what guests may see.
library;

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';

import '../../support/manual_timers.dart';

MemeImage _template(String id) => MemeImage(
  asset: MediaAsset(id: id.padRight(64, '0'), mimeType: 'image/png'),
);

const _set = MemeSetRef(id: 'set', versionId: 'v1', name: 'classic');

void main() {
  late QuizEngineBloc engine;
  late ManualTimers timers;

  Future<void> send(QuizEngineEvent event) async {
    engine.add(event);
    await pumpEventQueue();
  }

  MemeState meme() => engine.state.game.meme!;

  Future<void> start({
    int players = 3,
    int templates = 6,
    int rounds = 2,
    int writeSeconds = 60,
    int voteSeconds = 20,
    int rerolls = 2,
  }) async {
    timers = ManualTimers();
    engine = QuizEngineBloc(
      meme: MemeState.start(
        MemeFormat(
          sets: const [_set],
          rounds: rounds,
          writeSeconds: writeSeconds,
          voteSeconds: voteSeconds,
          rerolls: rerolls,
        ),
        [for (var i = 0; i < templates; i++) _template('t$i')],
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

  Future<void> submitAll({bool done = true}) async {
    for (final MapEntry(key: player, value: image)
        in meme().assignments.entries) {
      await send(
        SubmitMemeEvent(
          playerId: player,
          entry: MemeEntry(imageId: image, texts: ['$player top', 'bottom']),
          done: done,
        ),
      );
    }
  }

  Future<void> rateAll(
    MemeVote Function(String voter, String author) vote,
  ) async {
    while (meme().phase == MemePhase.voting) {
      final author = meme().currentAuthorId!;
      final index = meme().votingIndex;
      for (final voter in meme().assignments.keys) {
        if (voter == author) continue;
        await send(
          RateMemeEvent(
            playerId: voter,
            votingIndex: index,
            vote: vote(voter, author),
          ),
        );
      }
      // Everybody rated: the meme stays for its short pause (#136).
      if (meme().phase == MemePhase.voting && meme().votingIndex == index) {
        expect(meme().votesComplete, isTrue);
        timers.advance(memeVotePause);
        await pumpEventQueue();
      }
    }
  }

  test(
    'a round: everybody gets a different template, hands in, rates',
    () async {
      await start();
      await send(const StartMemeRoundEvent());
      expect(meme().phase, MemePhase.writing);
      expect(meme().round, 1);
      expect(meme().assignments.values.toSet(), hasLength(3));
      expect(meme().deadlineMicros, 60 * 1000000);

      await submitAll();
      // Everybody handed in: the vote starts without waiting.
      expect(meme().phase, MemePhase.voting);
      expect(meme().votingOrder.toSet(), {'p1', 'p2', 'p3'});

      await rateAll((voter, author) => MemeVote.like);
      expect(meme().phase, MemePhase.roundResult);
      expect(meme().results, hasLength(3));
      // Two likes each (×2 points), approval 100 % (×2), but nobody gave a
      // Meme Buddy: −10 % → 4 × 2 × 0.9 = 7.2.
      for (final result in meme().results) {
        expect(result.likes, 2);
        expect(result.gaveBuddy, isFalse);
        expect(result.points, 7);
        expect(engine.state.game.scores.scoreOf(result.authorId), 7);
      }
    },
  );

  group('the vote waits a moment (#135, #136, #137)', () {
    Future<String> rateAllButOne() async {
      final author = meme().currentAuthorId!;
      final voters = [
        for (final id in meme().assignments.keys)
          if (id != author) id,
      ];
      for (final voter in voters.skip(1)) {
        await send(
          RateMemeEvent(
            playerId: voter,
            votingIndex: meme().votingIndex,
            vote: MemeVote.like,
          ),
        );
      }
      return voters.first;
    }

    test('after the last rating the meme stays for the pause', () async {
      await start();
      await send(const StartMemeRoundEvent());
      await submitAll();
      final last = await rateAllButOne();
      expect(meme().votesComplete, isFalse);
      timers.advance(const Duration(seconds: 5));
      await send(
        RateMemeEvent(playerId: last, votingIndex: 0, vote: MemeVote.dislike),
      );
      expect(meme().votingIndex, 0);
      expect(meme().votesComplete, isTrue);
      expect(
        meme().deadlineMicros,
        timers.nowMicros + memeVotePause.inMicroseconds,
      );
      // Everybody sees that the vote is done, and the own rating.
      expect(meme().forGuests().votesComplete, isTrue);
      expect(meme().personalizedFor(last).votes['0']?[last], MemeVote.dislike);
      // A change of mind in the pause still counts and keeps the pause.
      final deadline = meme().deadlineMicros;
      await send(
        RateMemeEvent(playerId: last, votingIndex: 0, vote: MemeVote.like),
      );
      expect(meme().votes[meme().currentAuthorId]![last], MemeVote.like);
      expect(meme().deadlineMicros, deadline);
      timers.advance(memeVotePause);
      await pumpEventQueue();
      expect(meme().votingIndex, 1);
      expect(meme().votesComplete, isFalse);
    });

    test('a rating in the pause after the time ran out counts', () async {
      await start();
      await send(const StartMemeRoundEvent());
      await submitAll();
      timers.advance(const Duration(seconds: 21));
      await pumpEventQueue();
      expect(meme().votingIndex, 0);
      expect(meme().votesComplete, isTrue);
      final author = meme().currentAuthorId!;
      final late = meme().assignments.keys.firstWhere((id) => id != author);
      await send(
        RateMemeEvent(playerId: late, votingIndex: 0, vote: MemeVote.like),
      );
      expect(meme().votes[author]![late], MemeVote.like);
      timers.advance(memeVotePause);
      await pumpEventQueue();
      expect(meme().votingIndex, 1);
    });

    test('"Bewerten ohne Zeitlimit" waits for the host', () async {
      await start();
      await send(const SetMemeManualVotingEvent(true));
      expect(meme().manualVoting, isTrue);
      await send(const StartMemeRoundEvent());
      expect(
        meme().deadlineMicros,
        isNotNull,
        reason: 'writing keeps its clock',
      );
      await submitAll();
      expect(meme().phase, MemePhase.voting);
      expect(meme().deadlineMicros, isNull);
      expect(meme().phaseSeconds, 0);
      await rateAllButOne().then(
        (last) => send(
          RateMemeEvent(playerId: last, votingIndex: 0, vote: MemeVote.like),
        ),
      );
      expect(meme().votesComplete, isTrue);
      expect(meme().deadlineMicros, isNull);
      timers.advance(const Duration(hours: 1));
      await pumpEventQueue();
      expect(meme().votingIndex, 0);
      await send(const NextMemeEvent(votingIndex: 0));
      expect(meme().votingIndex, 1);
      // Switched off again: the clock is back for the meme on stage.
      await send(const SetMemeManualVotingEvent(false));
      expect(meme().deadlineMicros, isNotNull);
      // The setting survives a reset of the party.
      await send(const SetMemeManualVotingEvent(true));
      expect(meme().reset().manualVoting, isTrue);
      final saved = meme().copyWith(templates: const {});
      expect(MemeState.fromJson(saved.toJson()), saved);
    });
  });

  test(
    'nobody rates the own meme; the buddy is given once per round',
    () async {
      await start();
      await send(const StartMemeRoundEvent());
      await submitAll();
      final author = meme().currentAuthorId!;
      await send(
        RateMemeEvent(playerId: author, votingIndex: 0, vote: MemeVote.like),
      );
      expect(engine.state.notice, 'Diese Bewertung zählt nicht.');
      final voter = meme().assignments.keys.firstWhere((id) => id != author);
      await send(
        RateMemeEvent(
          playerId: voter,
          votingIndex: 0,
          vote: MemeVote.like,
          buddy: true,
        ),
      );
      expect(meme().buddies[voter], author);
      await send(const NextMemeEvent());
      final second = meme().currentAuthorId!;
      if (second != voter) {
        await send(
          RateMemeEvent(
            playerId: voter,
            votingIndex: 1,
            vote: MemeVote.like,
            buddy: true,
          ),
        );
        expect(
          engine.state.notice,
          'Der Meme Buddy dieser Runde ist schon vergeben.',
        );
      }
    },
  );

  test('rerolls are limited and avoid the current template', () async {
    await start(rerolls: 1);
    await send(const StartMemeRoundEvent());
    final before = meme().assignments['p1'];
    await send(const RerollMemeEvent('p1'));
    expect(meme().assignments['p1'], isNot(before));
    expect(meme().rerollsUsed['p1'], 1);
    expect(meme().shownCounts['p1']![before], 1);
    await send(const RerollMemeEvent('p1'));
    expect(engine.state.notice, 'Neu ziehen ist gerade nicht möglich.');
  });

  test(
    'counts which templates were drawn away and which used (#220)',
    () async {
      await start(players: 3, templates: 12);
      await send(const StartMemeRoundEvent());
      final away = meme().assignments['p1']!;
      await send(const RerollMemeEvent('p1'));
      expect(meme().rerolledCounts, {away: 1});
      final used = meme().assignments['p1']!;
      final drafted = meme().assignments['p2']!;
      await send(
        SubmitMemeEvent(
          playerId: 'p1',
          entry: MemeEntry(imageId: used, texts: const ['x']),
        ),
      );
      await send(
        SubmitMemeEvent(
          playerId: 'p2',
          entry: MemeEntry(imageId: drafted, texts: const ['not sent yet']),
          done: false,
        ),
      );
      // p3 wrote nothing: dealt only.
      await send(const CloseMemeWritingEvent());
      expect(meme().handedInCounts, {used: 1, drafted: 1});
      expect(meme().usedCounts, hasLength(3), reason: 'the draw still knows');
    },
  );

  test('when the time runs out drafts and empty templates count', () async {
    await start();
    await send(const StartMemeRoundEvent());
    final image = meme().assignments['p1']!;
    await send(
      SubmitMemeEvent(
        playerId: 'p1',
        entry: MemeEntry(imageId: image, texts: const ['draft']),
        done: false,
      ),
    );
    expect(meme().entries, isEmpty);
    timers.advance(const Duration(seconds: 61));
    await pumpEventQueue();
    expect(meme().phase, MemePhase.voting);
    expect(meme().entries['p1']!.texts, ['draft']);
    expect(meme().entries['p2']!.texts, isEmpty);
    // The vote times out meme by meme; each keeps a short pause in which
    // late ratings still count (#137).
    for (var i = 0; i < 3; i++) {
      timers.advance(const Duration(seconds: 21));
      await pumpEventQueue();
      expect(meme().votesComplete, isTrue);
      expect(meme().phaseSeconds, memeVotePause.inSeconds);
      timers.advance(memeVotePause);
      await pumpEventQueue();
    }
    expect(meme().phase, MemePhase.roundResult);
    // Nobody rated anything: no points.
    expect(meme().results.every((r) => r.points == 0), isTrue);
  });

  test('without time limits the game waits for everybody', () async {
    await start();
    await send(const SetMemeNoTimeLimitsEvent(true));
    await send(const StartMemeRoundEvent());
    expect(meme().deadlineMicros, isNull);
    timers.advance(const Duration(hours: 1));
    await pumpEventQueue();
    expect(meme().phase, MemePhase.writing);
  });

  test('rating only part of the memes lowers the own points', () async {
    await start();
    await send(
      const SetMemeScoringEvent(
        MemeScoring(like: 1, neutral: 0, multiplier: 0, buddyMalusPercent: 0),
      ),
    );
    await send(const StartMemeRoundEvent());
    await submitAll();
    // p1 never rates; everybody else likes everything.
    while (meme().phase == MemePhase.voting) {
      final author = meme().currentAuthorId!;
      final index = meme().votingIndex;
      for (final voter in meme().assignments.keys) {
        if (voter == author || voter == 'p1') continue;
        await send(
          RateMemeEvent(
            playerId: voter,
            votingIndex: index,
            vote: MemeVote.like,
          ),
        );
      }
      if (meme().phase == MemePhase.voting && meme().votingIndex == index) {
        await send(NextMemeEvent(votingIndex: index));
      }
    }
    final p1 = meme().results.firstWhere((r) => r.authorId == 'p1');
    expect(p1.ratedShare, 0);
    expect(p1.points, 0);
    final p2 = meme().results.firstWhere((r) => r.authorId == 'p2');
    expect(p2.ratedShare, 1);
    // One like (p3; p1 did not rate).
    expect(p2.points, 1);
  });

  test('devices without the sets are not dealt in', () async {
    await start();
    await send(const ReportMemeSetsEvent(playerId: 'p1', available: []));
    expect(meme().missingSets['p1'], ['set']);
    await send(const ReportMemeSetsEvent(playerId: 'p2', available: [_set]));
    await send(const StartMemeRoundEvent());
    expect(meme().assignments.keys, isNot(contains('p1')));
    expect(meme().assignments.keys, contains('p2'));
  });

  test('after the last round the party ends; reset starts over', () async {
    await start(rounds: 1, players: 2);
    await send(const StartMemeRoundEvent());
    await submitAll();
    await rateAll((voter, author) => MemeVote.neutral);
    expect(meme().phase, MemePhase.roundResult);
    await send(const StartMemeRoundEvent());
    expect(meme().phase, MemePhase.finished);
    expect(meme().history, hasLength(1));
    expect(meme().reset().phase, MemePhase.lobby);
  });

  test('guests see neither authors nor other players\' templates', () async {
    await start();
    await send(const StartMemeRoundEvent());
    final host = engine.state.game;
    final guest = GameState.fromJson(host.redactedForPlayers().toJson());
    // Who plays is known (for "2 of 3 handed in"), which template is not.
    expect(guest.meme!.assignments.keys, host.meme!.assignments.keys);
    expect(guest.meme!.assignments.values.toSet(), {''});
    expect(guest.meme!.templates, isEmpty);
    final p1 = host.personalizedFor(guest, 'p1');
    expect(p1.meme!.assignments.keys, host.meme!.assignments.keys);
    expect(
      {
        for (final entry in p1.meme!.assignments.entries)
          if (entry.value.isNotEmpty) entry.key,
      },
      {'p1'},
    );
    expect(p1.meme!.templates.keys, [host.meme!.assignments['p1']]);

    await submitAll();
    final voting = engine.state.game;
    final tv = voting.redactedForPlayers().meme!;
    expect(tv.currentEntry, isNotNull);
    expect(tv.currentEntry!.authorId, isNull);
    expect(tv.votingOrder, ['0', '1', '2']);
    final author = voting.meme!.currentAuthorId!;
    expect(
      voting
          .personalizedFor(voting.redactedForPlayers(), author)
          .meme!
          .ownMemeOnStage,
      isTrue,
    );
    await rateAll((voter, author) => MemeVote.like);
    final result = engine.state.game.redactedForPlayers().meme!;
    expect(result.results.map((r) => r.authorId).toSet(), {'p1', 'p2', 'p3'});
  });

  test('the autopilot only starts the next round', () async {
    await start();
    await send(const StartGameEvent());
    expect(
      nextAutopilotStep(engine.state.game, 0)?.event,
      const StartMemeRoundEvent(),
    );
    await send(const StartMemeRoundEvent());
    expect(nextAutopilotStep(engine.state.game, 0), isNull);
  });

  group('feedback on the templates', () {
    test('a verdict only for the own template, while captioning', () async {
      await start();
      await send(const StartMemeRoundEvent());
      final own = meme().assignments['p1']!;
      final other = meme().assignments['p2']!;
      await send(
        RateMemeTemplateEvent(
          playerId: 'p1',
          imageId: own,
          verdict: MemeTemplateVerdict.bad,
        ),
      );
      await send(
        RateMemeTemplateEvent(
          playerId: 'p1',
          imageId: other,
          verdict: MemeTemplateVerdict.good,
        ),
      );
      expect(meme().templateVerdicts, {
        own: {'p1': MemeTemplateVerdict.bad},
      });
      expect(meme().verdictsOf(own), (good: 0, bad: 1));
      // The player sees the own verdict, nobody else sees any.
      expect(
        meme().personalizedFor('p1').templateVerdicts[own]?['p1'],
        MemeTemplateVerdict.bad,
      );
      expect(meme().personalizedFor('p2').templateVerdicts, isEmpty);
      expect(meme().forGuests().templateVerdicts, isEmpty);
      // Taken back.
      await send(
        RateMemeTemplateEvent(playerId: 'p1', imageId: own, verdict: null),
      );
      expect(meme().templateVerdicts, isEmpty);
    });

    test('extra texts become a box suggestion when asked for', () async {
      await start(players: 2);
      await send(const StartMemeRoundEvent());
      final image = meme().assignments['p1']!;
      const extra = MemeTextBox(
        left: 0.1,
        top: 0.4,
        right: 0.5,
        bottom: 0.5,
        whiteBackground: true,
      );
      await send(
        SubmitMemeEvent(
          playerId: 'p1',
          entry: MemeEntry(
            imageId: image,
            extras: const [MemeExtraText(box: extra, text: 'hi')],
          ),
          suggestBoxes: true,
        ),
      );
      final suggestion = meme().suggestionsFor(image).single;
      expect(suggestion.playerId, 'p1');
      expect(suggestion.boxes, [...MemeTextBox.classic, extra]);
      expect(meme().forGuests().boxSuggestions, isEmpty);
      expect(meme().personalizedFor('p1').boxSuggestions, isEmpty);

      // Not between rounds: the texts belong to the boxes they were
      // written for.
      await send(ApplyMemeBoxesEvent(imageId: image, boxes: suggestion.boxes));
      expect(meme().templates[image]!.boxes, isEmpty);

      await send(
        SubmitMemeEvent(
          playerId: 'p2',
          entry: MemeEntry(imageId: meme().assignments['p2']!),
        ),
      );
      await rateAll((voter, author) => MemeVote.like);
      expect(meme().phase, MemePhase.roundResult);
      // The result keeps the boxes it was rated with.
      final result = meme().results.firstWhere((r) => r.authorId == 'p1');
      expect(result.boxes, MemeTextBox.classic);

      await send(ApplyMemeBoxesEvent(imageId: image, boxes: suggestion.boxes));
      expect(meme().templates[image]!.boxes, suggestion.boxes);
      expect(meme().boxSuggestions, isEmpty);
      expect(
        meme().results.firstWhere((r) => r.authorId == 'p1').boxes,
        MemeTextBox.classic,
      );
      // The state survives a save (test templates have no valid ids).
      final saved = meme().copyWith(templates: const {});
      expect(MemeState.fromJson(saved.toJson()), saved);
      // How late every author stood is kept for the next order, host-only.
      expect(saved.votingLateness.keys, unorderedEquals(meme().votingOrder));
      expect(saved.votingLateness.values.fold(0.0, (a, b) => a + b), 0);
      expect(meme().forGuests().votingLateness, isEmpty);
      expect(meme().personalizedFor('p1').votingLateness, isEmpty);
    });

    test('without the wish or without extras nothing is suggested', () async {
      await start(players: 2);
      await send(const StartMemeRoundEvent());
      await send(
        SubmitMemeEvent(
          playerId: 'p1',
          entry: MemeEntry(imageId: meme().assignments['p1']!),
          suggestBoxes: true,
        ),
      );
      await send(
        SubmitMemeEvent(
          playerId: 'p2',
          entry: MemeEntry(
            imageId: meme().assignments['p2']!,
            extras: const [
              MemeExtraText(
                box: MemeTextBox(left: 0, top: 0, right: 1, bottom: 0.2),
                text: 'x',
              ),
            ],
          ),
        ),
      );
      expect(meme().boxSuggestions, isEmpty);
    });

    test('the host discards a suggestion; feedback survives a reset', () async {
      await start(players: 2);
      await send(const StartMemeRoundEvent());
      final image = meme().assignments['p1']!;
      await send(
        RateMemeTemplateEvent(
          playerId: 'p1',
          imageId: image,
          verdict: MemeTemplateVerdict.good,
        ),
      );
      await send(
        SubmitMemeEvent(
          playerId: 'p1',
          entry: MemeEntry(
            imageId: image,
            extras: const [
              MemeExtraText(
                box: MemeTextBox(left: 0, top: 0, right: 1, bottom: 0.2),
                text: 'x',
              ),
            ],
          ),
          suggestBoxes: true,
        ),
      );
      expect(meme().reset().boxSuggestions, hasLength(1));
      expect(meme().reset().templateVerdicts, isNotEmpty);
      await send(DismissMemeSuggestionEvent(imageId: image, playerId: 'p1'));
      expect(meme().boxSuggestions, isEmpty);
    });
  });

  test('the host picks the style of the party; it survives a reset', () async {
    await start();
    expect(meme().style, LookStyle.standard);
    await send(const SetMemeStyleEvent(LookStyle.arcade));
    expect(meme().style, LookStyle.arcade);
    // Guests draw the same style, in the lobby and in a round.
    expect(meme().forGuests().style, LookStyle.arcade);
    await send(const StartMemeRoundEvent());
    expect(meme().personalizedFor('p1').style, LookStyle.arcade);
    expect(meme().reset().style, LookStyle.arcade);
    // A snapshot carries it; one from before styles, or with a style this
    // version does not know, plays in the standard one.
    final json = MemeState.start(
      const MemeFormat(sets: [_set]),
      const [],
    ).copyWith(style: LookStyle.arcade).toJson();
    expect(MemeState.fromJson(json).style, LookStyle.arcade);
    expect(
      MemeState.fromJson({...json}..remove('style')).style,
      LookStyle.standard,
    );
    expect(
      MemeState.fromJson({...json, 'style': 'vaporwave'}).style,
      LookStyle.standard,
    );
  });

  test(
    'with the shuffle every round after the first changes the style',
    () async {
      await start(rounds: 4, players: 2);
      await send(const SetMemeStyleEvent(LookStyle.comic));
      await send(const SetMemeStyleShuffleEvent(true));
      expect(meme().shuffleStyle, isTrue);
      // The first round keeps what the host picked.
      await send(const StartMemeRoundEvent());
      expect(meme().style, LookStyle.comic);
      for (var round = 2; round <= 4; round++) {
        final before = meme().style;
        await submitAll();
        await rateAll((voter, author) => MemeVote.neutral);
        await send(const StartMemeRoundEvent());
        expect(meme().round, round);
        expect(meme().style, isNot(before));
      }
      // Without it the style stays.
      await send(const SetMemeStyleShuffleEvent(false));
      expect(meme().reset().shuffleStyle, isFalse);
      expect(
        MemeState.fromJson(
          MemeState.start(
            const MemeFormat(sets: [_set]),
            const [],
          ).copyWith(shuffleStyle: true).toJson(),
        ).shuffleStyle,
        isTrue,
      );
    },
  );

  test('the party sounds like its style, from guest snapshots only', () async {
    await start(players: 3);
    await send(const SetMemeStyleEvent(LookStyle.vhs));
    GameState tv() => engine.state.game.copyWith(meme: meme().forGuests());
    var before = tv();
    (LookStyle, MemeSting)? step() {
      final after = tv();
      final sound = memeSting(before, after);
      before = after;
      return sound;
    }

    // Nothing without a snapshot to compare with, nothing while writing.
    expect(memeSting(null, tv()), isNull);
    await send(const StartMemeRoundEvent());
    expect(step(), isNull);
    await submitAll();
    expect(meme().phase, MemePhase.voting);
    expect(step(), (LookStyle.vhs, MemeSting.arrive));
    expect(step(), isNull);

    // A rating is heard, the next meme arrives, the result is the win.
    final author = meme().currentAuthorId!;
    final voters = [
      for (final id in meme().assignments.keys)
        if (id != author) id,
    ];
    await send(
      RateMemeEvent(
        playerId: voters.first,
        votingIndex: meme().votingIndex,
        vote: MemeVote.like,
      ),
    );
    expect(step(), (LookStyle.vhs, MemeSting.vote));
    await send(
      RateMemeEvent(
        playerId: voters.last,
        votingIndex: meme().votingIndex,
        vote: MemeVote.dislike,
      ),
    );
    expect(step(), (LookStyle.vhs, MemeSting.vote));
    timers.advance(memeVotePause);
    await pumpEventQueue();
    expect(meme().votingIndex, 1);
    expect(step(), (LookStyle.vhs, MemeSting.arrive));
    await rateAll((voter, author) => MemeVote.neutral);
    expect(meme().phase, MemePhase.roundResult);
    expect(step(), (LookStyle.vhs, MemeSting.win));

    // The host's switch for the TV sounds silences the party too.
    final quiet = tv().copyWith(tvSounds: false);
    expect(memeSting(before.copyWith(meme: null), quiet), isNull);
    expect(
      memeSting(
        tv().copyWith(
          meme: meme().forGuests().copyWith(phase: MemePhase.voting),
        ),
        quiet,
      ),
      isNull,
    );
    expect(
      memeStingAsset(LookStyle.vhs, MemeSting.win),
      'assets/sounds/meme/vhs_win.wav',
    );
  });

  test('every style has its three sounds in the bundle', () {
    for (final style in LookStyle.values) {
      for (final sting in MemeSting.values) {
        final file = File(memeStingAsset(style, sting));
        expect(file.existsSync(), isTrue, reason: file.path);
        expect(file.lengthSync(), lessThan(64 * 1024), reason: file.path);
      }
    }
  });
}
