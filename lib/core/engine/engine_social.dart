part of 'quiz_engine_bloc.dart';

/// Thumbs for questions (#173), host settings of reactions and chat (#106,
/// #112) and the local path of
/// the preview; reactions and messages themselves never enter `GameState`.
extension _SocialRules on QuizEngineBloc {
  GameState _withAvatar(GameState game, Player player, String? avatarId) {
    avatars.keep(game.players.keys);
    return game.copyWith(
      players: {
        ...game.players,
        player.id: player.copyWith(avatarId: avatarId),
      },
    );
  }

  void _registerSocial() {
    on<SetReactionPolicyEvent>((event, emit) {
      if (state.game.reactionPolicy == event.policy) return;
      emit(_publish(state.game.copyWith(reactionPolicy: event.policy)));
    });
    on<SetChatSettingsEvent>((event, emit) {
      final game = state.game;
      final enabled = event.enabled ?? game.chatEnabled;
      final onTv = event.onTv ?? game.chatOnTv;
      final teams = event.teams ?? game.teamChat;
      if (enabled == game.chatEnabled &&
          onTv == game.chatOnTv &&
          teams == game.teamChat) {
        return;
      }
      emit(
        _publish(
          game.copyWith(chatEnabled: enabled, chatOnTv: onTv, teamChat: teams),
        ),
      );
    });
    on<SetLookStyleEvent>((event, emit) {
      final game = state.game;
      if (game.meme case final meme?) {
        if (meme.style == event.style) return;
        emit(_publish(game.copyWith(meme: meme.copyWith(style: event.style))));
        return;
      }
      if (game.lookStyle == event.style) return;
      emit(_publish(game.copyWith(lookStyle: event.style)));
    });
    on<SetShowAwardsEvent>((event, emit) {
      if (state.game.showAwards == event.value) return;
      emit(_publish(state.game.copyWith(showAwards: event.value)));
    });
    on<SetTvRoomCodeEvent>((event, emit) {
      if (state.game.tvRoomCode == event.shown) return;
      emit(_publish(state.game.copyWith(tvRoomCode: event.shown)));
    });
    on<SetTvLightEvent>((event, emit) {
      if (state.game.tvLight == event.light) return;
      emit(_publish(state.game.copyWith(tvLight: event.light)));
    });
    on<SetTvColorVisionEvent>((event, emit) {
      if (state.game.tvColorVision == event.vision) return;
      emit(_publish(state.game.copyWith(tvColorVision: event.vision)));
    });
    on<PlayerAvatarChangedEvent>((event, emit) {
      final game = state.game;
      final player = game.players[event.playerId];
      if (player == null ||
          player.avatarId == event.avatarId ||
          (event.avatarId != null &&
              (!game.allowAvatars ||
                  avatars.bytesOf(event.avatarId!) == null))) {
        return;
      }
      emit(_publish(_withAvatar(game, player, event.avatarId)));
    });
    on<RemovePlayerAvatarEvent>((event, emit) {
      final player = state.game.players[event.playerId];
      avatars.remove(event.playerId, block: true);
      if (player?.avatarId == null) return;
      emit(_publish(_withAvatar(state.game, player!, null)));
    });
    on<SetAvatarPolicyEvent>((event, emit) {
      final game = state.game;
      if (game.allowAvatars == event.allowed) return;
      if (!event.allowed) avatars.clear();
      emit(
        _publish(
          game.copyWith(
            allowAvatars: event.allowed,
            players: {
              for (final player in game.players.values)
                player.id: event.allowed
                    ? player
                    : player.copyWith(avatarId: null),
            },
          ),
        ),
      );
    });
    on<SetTvSoundsEvent>((event, emit) {
      if (state.game.tvSounds == event.enabled) return;
      emit(_publish(state.game.copyWith(tvSounds: event.enabled)));
    });
    on<MutePlayerEvent>((event, emit) {
      final game = state.game;
      final muted = {...game.mutedPlayerIds};
      if (!(event.muted
          ? muted.add(event.playerId)
          : muted.remove(event.playerId))) {
        return;
      }
      if (event.muted) social.deleteFrom(event.playerId);
      emit(_publish(game.copyWith(mutedPlayerIds: muted)));
    });
    on<RateQuestionEvent>((event, emit) {
      final game = state.game;
      final RateQuestionEvent(:playerId, :questionId, :up) = event;
      if (!game.isFinished ||
          game.meme != null ||
          !game.players.containsKey(playerId) ||
          !game.completedQuestionIds.contains(questionId) ||
          game.questionRatings[questionId]?[playerId] == up) {
        return;
      }
      emit(
        _publish(
          game.copyWith(
            questionRatings: {
              ...game.questionRatings,
              questionId: {
                for (final entry
                    in (game.questionRatings[questionId] ?? const {}).entries)
                  if (entry.key != playerId) entry.key: entry.value,
                playerId: ?up,
              },
            },
          ),
        ),
      );
    });
    on<DeleteChatEvent>((event, _) => social.delete(event.entryId));
    on<ReactEvent>((event, emit) {
      if (react(event.playerId, event.reaction) case final refusal?) {
        emit(state.copyWith(notice: refusal.name));
      }
    });
    on<PostChatEvent>((event, emit) {
      if (postChat(event.playerId, event.text, toTeam: event.toTeam)
          case final refusal?) {
        emit(state.copyWith(notice: refusal.name));
      }
    });
  }
}
