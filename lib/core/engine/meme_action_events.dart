/// Maps a player's Meme-Party action (#116) to its engine event; shared by
/// the server hub and the preview's local players.
library;

import '../protocol/messages.dart';
import 'quiz_engine_event.dart';

/// The engine event of [action] by [playerId].
QuizEngineEvent memeEventOf(String playerId, MemeAction action) =>
    switch (action) {
      MemeRerollAction() => RerollMemeEvent(playerId),
      MemeSubmitAction(:final entry, :final done, :final suggestBoxes) =>
        SubmitMemeEvent(
          playerId: playerId,
          entry: entry,
          done: done,
          suggestBoxes: suggestBoxes,
        ),
      MemeTemplateVerdictAction(:final imageId, :final verdict) =>
        RateMemeTemplateEvent(
          playerId: playerId,
          imageId: imageId,
          verdict: verdict,
        ),
      MemeRateAction(:final votingIndex, :final vote, :final buddy) =>
        RateMemeEvent(
          playerId: playerId,
          votingIndex: votingIndex,
          vote: vote,
          buddy: buddy,
        ),
      MemeGuessAction(:final votingIndex, :final authorId) =>
        GuessMemeAuthorEvent(
          playerId: playerId,
          votingIndex: votingIndex,
          authorId: authorId,
        ),
      MemeFinaleVoteAction(:final authorId) => VoteMemeFinaleEvent(
        playerId: playerId,
        authorId: authorId,
      ),
      MemeSetsAction(:final available) => ReportMemeSetsEvent(
        playerId: playerId,
        available: available,
      ),
    };
