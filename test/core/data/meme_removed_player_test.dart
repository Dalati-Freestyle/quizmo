/// A player removed in the middle of a vote (#225): their meme still ends its
/// round, but they get no points any more, so the saved game stays valid.
library;

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/session_checkpoint.dart';
import 'package:quizmo/core/data/session_recovery.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';

const _epoch = 1700000000000000;

void main() {
  test('the round of a removed player is saved for recovery', () async {
    final quiz = Quiz(
      id: 'memes',
      name: 'Memes',
      description: 'd',
      category: 'c',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
      format: const MemeFormat(
        sets: [MemeSetRef(id: 'set', versionId: 'v1', name: 'classic')],
        rounds: 2,
      ),
    );
    final engine = QuizEngineBloc(
      meme: MemeState.start(quiz.format as MemeFormat, [
        for (var i = 0; i < 4; i++)
          MemeImage(
            asset: MediaAsset(
              id: '$i'.padRight(64, '0'),
              mimeType: 'image/png',
            ),
          ),
      ]),
      random: math.Random(1),
      now: () => _epoch,
    );
    addTearDown(engine.close);
    Future<void> send(QuizEngineEvent event) async {
      engine.add(event);
      await pumpEventQueue();
    }

    MemeState meme() => engine.state.game.meme!;
    for (final id in ['one', 'two', 'three']) {
      engine.resumeTokenHashes[id] = hashResumeToken('private-$id');
      await send(PlayerJoinedEvent(Player(id: id, name: id)));
    }
    await send(const StartGameEvent());
    await send(const StartMemeRoundEvent());
    for (final MapEntry(key: player, value: image)
        in meme().assignments.entries) {
      await send(
        SubmitMemeEvent(
          playerId: player,
          entry: MemeEntry(imageId: image, texts: const ['x']),
        ),
      );
    }
    final removed = meme().currentAuthorId!;
    for (final voter in ['one', 'two', 'three']) {
      if (voter == removed) continue;
      await send(
        RateMemeEvent(playerId: voter, votingIndex: 0, vote: MemeVote.like),
      );
    }
    await send(KickPlayerEvent(removed));
    while (meme().phase == MemePhase.voting) {
      await send(NextMemeEvent(votingIndex: meme().votingIndex));
    }
    final game = engine.state.game;
    expect(meme().results, hasLength(3));
    expect(game.scores.byPlayer.keys, unorderedEquals(game.players.keys));
    SessionCheckpoint(
      sessionId: 'recovery-session-123456789',
      quiz: quiz,
      game: game,
      savedAtMicros: _epoch,
      resumeTokenHashes: Map.of(engine.resumeTokenHashes),
    ).validate();
  });
}
