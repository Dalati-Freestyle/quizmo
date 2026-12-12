part of 'quiz_engine_bloc.dart';

/// Host settings of reactions and chat (#106, #112) and the local path of
/// the preview; reactions and messages themselves never enter `GameState`.
extension _SocialRules on QuizEngineBloc {
  void _registerSocial() {
    on<SetReactionPolicyEvent>((event, emit) {
      if (state.game.reactionPolicy == event.policy) return;
      emit(_publish(state.game.copyWith(reactionPolicy: event.policy)));
    });
    on<SetChatSettingsEvent>((event, emit) {
      final game = state.game;
      final enabled = event.enabled ?? game.chatEnabled;
      final onTv = event.onTv ?? game.chatOnTv;
      if (enabled == game.chatEnabled && onTv == game.chatOnTv) return;
      emit(_publish(game.copyWith(chatEnabled: enabled, chatOnTv: onTv)));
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
    on<DeleteChatEvent>((event, _) => social.delete(event.entryId));
    on<ReactEvent>((event, emit) {
      if (react(event.playerId, event.reaction) case final refusal?) {
        emit(state.copyWith(notice: refusal.name));
      }
    });
    on<PostChatEvent>((event, emit) {
      if (postChat(event.playerId, event.text) case final refusal?) {
        emit(state.copyWith(notice: refusal.name));
      }
    });
  }
}
