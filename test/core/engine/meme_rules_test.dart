/// Meme-Party (#116): template choice, ratings and points.
library;

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/meme_rules.dart';
import 'package:quizmo/core/engine/scoring_rules.dart';
import 'package:quizmo/core/models/models.dart';

void main() {
  group('template choice', () {
    test('prefers templates handed in least, then least seen', () {
      final random = math.Random(1);
      expect(
        pickMemeTemplate(
          pool: ['a', 'b', 'c'],
          random: random,
          used: {'a': 1, 'b': 0, 'c': 0},
          shownToPlayer: {'b': 2, 'c': 0},
        ),
        'c',
      );
      expect(
        pickMemeTemplate(
          pool: ['a', 'b', 'c'],
          random: random,
          shownToPlayer: {'a': 1, 'b': 1, 'c': 1},
          shownTotal: {'a': 3, 'b': 1, 'c': 2},
        ),
        'b',
      );
    });

    test('skips taken and current templates while others are left', () {
      for (var seed = 0; seed < 20; seed++) {
        final pick = pickMemeTemplate(
          pool: ['a', 'b', 'c'],
          random: math.Random(seed),
          taken: {'a'},
          current: 'b',
        );
        expect(pick, 'c');
      }
      // A pool smaller than the group repeats templates.
      expect(
        pickMemeTemplate(pool: ['a'], random: math.Random(1), taken: {'a'}),
        'a',
      );
      expect(pickMemeTemplate(pool: [], random: math.Random(1)), isNull);
    });
  });

  group('points', () {
    const scoring = MemeScoring(like: 2, neutral: 0, dislike: 0, multiplier: 3);

    int points(
      MemeTally tally, {
      int voters = 4,
      double rated = 1,
      bool buddy = true,
      MemeScoring rule = scoring,
    }) => memeRoundPoints(
      tally: tally,
      possibleVoters: voters,
      scoring: rule,
      ratedShare: rated,
      gaveBuddy: buddy,
    );

    test('the examples of the ticket', () {
      // 5 players, like +2, multiplier 3: 2 likes and 2 neutral → 10.
      expect(points((likes: 2, neutrals: 2, dislikes: 0, buddies: 0)), 10);
      // 4 likes → 8 × (1 + 3) = 32.
      expect(points((likes: 4, neutrals: 0, dislikes: 0, buddies: 0)), 32);
    });

    test('a buddy counts as two likes, dislikes lower the approval', () {
      final tally = tallyMeme(
        'author',
        {
          'a': MemeVote.like,
          'b': MemeVote.dislike,
          'c': MemeVote.like,
          'author': MemeVote.like,
        },
        {'c': 'author', 'x': 'other'},
      );
      expect(tally, (likes: 1, neutrals: 0, dislikes: 1, buddies: 1));
      // (1 + 2 − 1) / 4 = 0.5.
      expect(memeApproval(tally, 4), 0.5);
      // Base (1 + 2) × 2 = 6, × 2.5 = 15.
      expect(points(tally), 15);
      expect(
        memeApproval((likes: 0, neutrals: 0, dislikes: 3, buddies: 0), 4),
        0,
      );
      // Buddies can lift the approval above 100 %.
      expect(
        memeApproval((likes: 3, neutrals: 0, dislikes: 0, buddies: 1), 4),
        1.25,
      );
    });

    test('rating only half of the memes halves the points', () {
      const tally = (likes: 4, neutrals: 0, dislikes: 0, buddies: 0);
      expect(points(tally, rated: 0.5), 16);
    });

    test('no Meme Buddy costs the configured share of the round', () {
      const tally = (likes: 4, neutrals: 0, dislikes: 0, buddies: 0);
      expect(points(tally, buddy: false), 24);
      // Half rated and no buddy: 32 × 0.5 × 0.75 = 12.
      expect(points(tally, rated: 0.5, buddy: false), 12);
    });

    test('negative dislike points are possible', () {
      expect(
        points((
          likes: 0,
          neutrals: 0,
          dislikes: 2,
          buddies: 0,
        ), rule: const MemeScoring(dislike: -1, multiplier: 3)),
        -2,
      );
    });
  });
}
