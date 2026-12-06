part of 'quiz_engine_bloc.dart';

/// Creative tasks (#101): the gallery when the answers close and the vote.
extension _CreativeRules on QuizEngineBloc {
  void _registerCreative() {
    on<CastVoteEvent>((event, emit) {
      final game = state.game;
      final round = game.round;
      final voter = game.participantId(game.players[event.playerId]);
      final entry = round.gallery
          .where((entry) => entry.id == event.entryId)
          .firstOrNull;
      final author = game.participantId(game.players[entry?.playerId]);
      if (!round.voting || voter == null || entry == null) {
        emit(state.copyWith(notice: 'Gerade wird nicht abgestimmt.'));
        return;
      }
      if (author == voter) {
        emit(
          state.copyWith(notice: 'Für den eigenen Beitrag geht keine Stimme.'),
        );
        return;
      }
      emit(
        _publish(
          game.copyWith(
            round: round.copyWith(votes: {...round.votes, voter: entry.id}),
          ),
        ),
      );
    });
    on<StoreCreativeUploadEvent>((event, emit) {
      storeCreativeUpload(event.playerId, event.bytes, event.mimeType);
    });
  }

  /// [game] with the gallery of a creative task once its answers closed.
  GameState _withGallery(GameState game) {
    final round = game.round;
    final question = round.question;
    creativeUploads.keepRound(round.startedAtHostMicros);
    if (question is! CreativeQuestion ||
        round.status == RoundStatus.acceptingAnswers ||
        round.status == RoundStatus.idle ||
        round.gallery.isNotEmpty ||
        round.answers.isEmpty) {
      return game;
    }
    final answers = displayOrder(
      round.answers.values.toList(),
      '${question.id}|${round.startedAtHostMicros}',
      avoid: const [],
    );
    return game.copyWith(
      round: round.copyWith(
        gallery: [
          for (final (index, answer) in answers.indexed)
            if (answer case final CreativeAnswer creative)
              GalleryEntry(
                id: 'g${index + 1}',
                playerId: creative.playerId,
                assetId: creative.assetId,
                mimeType:
                    creativeUploads[creative.assetId ?? '']?.mimeType ??
                    'image/jpeg',
                text: creative.text,
                aspectRatio: creative.assetId == null
                    ? null
                    : creativeUploads[creative.assetId!]?.aspectRatio,
              ),
        ],
      ),
    );
  }
}
