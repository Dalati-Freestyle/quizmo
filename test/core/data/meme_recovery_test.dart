/// A Meme-Party is saved for recovery like every other game (#116): its
/// points are booked per round, not per question.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/session_checkpoint.dart';
import 'package:quizmo/core/data/session_recovery.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/engine/scoring_rules.dart';
import 'package:quizmo/core/models/models.dart';

const epoch = 1700000000000000;
const _set = MemeSetRef(id: 'set', versionId: 'v1', name: 'classic');

void main() {
  test('round ids of the Meme-Party', () {
    expect(memeRoundOfScoreId(memeRoundScoreId(3)), 3);
    expect(memeRoundOfScoreId(memeGuessScoreId(12)), 12);
    expect(memeRoundOfScoreId(memeRerollBonusScoreId(2)), 2);
    expect(memeRoundOfScoreId('meme-round-0'), isNull);
    expect(memeRoundOfScoreId(memeFinaleScoreId), isNull);
    expect(memeRoundOfScoreId('q1'), isNull);
  });

  test('a played Meme-Party round is saved and restored', () async {
    final quiz = Quiz(
      id: 'memes',
      name: 'Memes',
      description: 'd',
      category: 'c',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
      format: const MemeFormat(sets: [_set], rounds: 2),
    );
    final engine = QuizEngineBloc(
      meme: MemeState.start(quiz.format as MemeFormat, [
        for (var i = 0; i < 3; i++)
          MemeImage(
            asset: MediaAsset(
              id: '$i'.padRight(64, '0'),
              mimeType: 'image/png',
            ),
          ),
      ]),
      random: math.Random(1),
      now: () => epoch,
    );
    addTearDown(engine.close);
    Future<void> send(QuizEngineEvent event) async {
      engine.add(event);
      await pumpEventQueue();
    }

    for (final id in ['one', 'two']) {
      engine.resumeTokenHashes[id] = hashResumeToken('private-$id');
      await send(PlayerJoinedEvent(Player(id: id, name: id)));
    }
    await send(const StartGameEvent());
    await send(const StartMemeRoundEvent());
    for (final MapEntry(key: player, value: image)
        in engine.state.game.meme!.assignments.entries) {
      await send(
        SubmitMemeEvent(
          playerId: player,
          entry: MemeEntry(imageId: image, texts: const ['x']),
        ),
      );
    }
    while (engine.state.game.meme!.phase == MemePhase.voting) {
      final meme = engine.state.game.meme!;
      final voter = meme.votingOrder.firstWhere(
        (id) => id != meme.currentAuthorId,
      );
      await send(
        RateMemeEvent(
          playerId: voter,
          votingIndex: meme.votingIndex,
          vote: MemeVote.like,
          buddy: true,
        ),
      );
      // Rated by everybody: the host skips the short pause.
      await send(NextMemeEvent(votingIndex: meme.votingIndex));
    }
    final game = engine.state.game;
    expect(game.meme!.phase, MemePhase.roundResult);
    expect(game.scores.history, isNotEmpty);

    final checkpoint = SessionCheckpoint(
      sessionId: 'recovery-session-123456789',
      quiz: quiz,
      game: game.copyWith(hostTimeMicros: engine.hostNowMicros),
      savedAtMicros: epoch,
      resumeTokenHashes: Map.of(engine.resumeTokenHashes),
    );
    checkpoint.validate();
    final restored = RecoveryRecord(
      checkpoint.encode(),
      jsonEncode(quiz.toJson()),
    ).decode();
    expect(restored.game.meme, game.meme);
    expect(restored.game.scores, game.scores);

    // Points for right guesses are booked beside those of their round.
    final guessed = game.copyWith(
      hostTimeMicros: engine.hostNowMicros,
      scores: game.scores.apply(
        playerId: 'one',
        questionId: memeGuessScoreId(1),
        delta: const ScoreDelta(1, reason: "Wer war's? Runde 1"),
        atHostMicros: epoch,
      ),
    );
    // So is the bonus for drawing seldom, but only of a round played.
    GameState rewarded(int round) => game.copyWith(
      hostTimeMicros: engine.hostNowMicros,
      scores: game.scores.apply(
        playerId: 'one',
        questionId: memeRerollBonusScoreId(round),
        delta: ScoreDelta(2, reason: 'Bonus fürs Bild, Runde $round'),
        atHostMicros: epoch,
      ),
    );

    // The points of a finale (#245) belong to no round.
    final finale = game.copyWith(
      hostTimeMicros: engine.hostNowMicros,
      meme: game.meme!.copyWith(
        phase: MemePhase.finaleResult,
        playsFinale: true,
        finalePoints: 10,
        finale: const MemeFinale(
          memes: [
            MemeFinalist(round: 1, authorId: 'one'),
            MemeFinalist(round: 1, authorId: 'two'),
          ],
          step: 2,
          votes: {'one': 'two'},
          tally: {'one': 0, 'two': 1},
          points: 10,
        ),
      ),
      scores: game.scores.apply(
        playerId: 'two',
        questionId: memeFinaleScoreId,
        delta: const ScoreDelta(10, reason: 'Meme des Abends'),
        atHostMicros: epoch,
      ),
    );
    SessionCheckpoint saved(GameState game) => SessionCheckpoint(
      sessionId: 'recovery-session-123456789',
      quiz: quiz,
      game: game,
      savedAtMicros: epoch,
      resumeTokenHashes: Map.of(engine.resumeTokenHashes),
    );
    saved(guessed).validate();
    saved(rewarded(1)).validate();
    expect(saved(rewarded(9)).validate, throwsA(anything));
    saved(finale).validate();
    final again = RecoveryRecord(
      saved(finale).encode(),
      jsonEncode(quiz.toJson()),
    ).decode();
    expect(again.game.meme, finale.meme);
    expect(again.game.scores, finale.scores);
    // Points of a finale nobody played are not believed.
    expect(
      saved(finale.copyWith(meme: finale.meme!.copyWith(finale: null)))
          .validate,
      throwsA(anything),
    );
  });
}
