/// Live reactions (#106) and the chat (#112) on the player device, below the
/// game in `PlayerGameColumn` (so also in the preview).
library;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/models/models.dart';
import '../l10n/app_localizations.dart';
import '../settings/chat_settings.dart';
import 'player_session_cubit.dart';

/// Reaction buttons and the chat, each only when the host allows it.
class SocialBar extends StatefulWidget {
  const SocialBar({required this.state, super.key});

  final PlayerSessionState state;

  @override
  State<SocialBar> createState() => _SocialBarState();
}

class _SocialBarState extends State<SocialBar> {
  final _settings = ChatSettings.instance;
  final _text = TextEditingController();
  int _seen = 0;

  @override
  void initState() {
    super.initState();
    _settings.load();
    _seen = widget.state.chat.length;
  }

  @override
  void didUpdateWidget(SocialBar old) {
    super.didUpdateWidget(old);
    final chat = widget.state.chat;
    if (_settings.visible.value &&
        chat.isNotEmpty &&
        chat.last != (old.state.chat.isEmpty ? null : old.state.chat.last) &&
        chat.last.playerId != widget.state.playerId) {
      // Screen readers learn about new messages without moving the focus.
      SemanticsService.sendAnnouncement(
        View.of(context),
        context.tr('Chat: {0}: {1}', [chat.last.name, chat.last.text]),
        Directionality.of(context),
      );
    }
    _seen = chat.length;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _send(PlayerSessionCubit cubit) {
    final text = _text.text;
    if (cleanChatText(text).isEmpty) return;
    cubit.postChat(text);
    _text.clear();
  }

  String? _refusal(BuildContext context, String? code) => switch (code) {
    'chatMuted' => context.tr(
      'Die Spielleitung hat dich im Chat stummgeschaltet.',
    ),
    'chatThrottled' => context.tr('Nicht so schnell – kurz warten.'),
    'chatClosed' => context.tr('Chat ist während der Frage pausiert.'),
    'reactionThrottled' => context.tr('Nicht so schnell – kurz warten.'),
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final game = state.game;
    if (game == null || state.playerId == null) return const SizedBox.shrink();
    final cubit = context.read<PlayerSessionCubit>();
    final theme = Theme.of(context);
    // While players have to answer, closed reactions take no room.
    final reactions = game.reactionsOpen;
    return ValueListenableBuilder<bool>(
      valueListenable: _settings.visible,
      builder: (context, showChat, _) =>
          !reactions && !(game.chatEnabled && (showChat || !game.playersBusy))
          ? const SizedBox.shrink()
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    children: [
                      if (reactions)
                        Expanded(
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                for (final reaction in Reaction.values)
                                  IconButton(
                                    key: ValueKey('reaction-${reaction.name}'),
                                    tooltip: context.tr('Reaktion {0} senden', [
                                      reaction.emoji,
                                    ]),
                                    visualDensity: VisualDensity.compact,
                                    onPressed: () => cubit.react(reaction),
                                    icon: Text(
                                      reaction.emoji,
                                      style: const TextStyle(fontSize: 20),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        )
                      else
                        const Spacer(),
                      if (game.chatEnabled)
                        IconButton(
                          key: const ValueKey('chat-toggle'),
                          tooltip: context.tr(
                            showChat ? 'Chat ausblenden' : 'Chat anzeigen',
                          ),
                          isSelected: showChat,
                          onPressed: () => _settings.save(!showChat),
                          icon: Badge(
                            isLabelVisible:
                                !showChat && state.chat.length > _seen,
                            child: const Icon(Icons.chat_bubble_outline),
                          ),
                          selectedIcon: const Icon(Icons.chat_bubble),
                        ),
                    ],
                  ),
                ),
                if (_refusal(context, state.socialRefusal) case final message?)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Text(
                      message,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                  ),
                if (game.chatEnabled && showChat)
                  _ChatPanel(
                    state: state,
                    controller: _text,
                    onSend: () => _send(cubit),
                  ),
              ],
            ),
    );
  }
}

class _ChatPanel extends StatelessWidget {
  const _ChatPanel({
    required this.state,
    required this.controller,
    required this.onSend,
  });

  final PlayerSessionState state;
  final TextEditingController controller;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final game = state.game!;
    final theme = Theme.of(context);
    final open = game.chatOpen;
    final entries = state.chat.reversed.take(30).toList();
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 160),
            child: entries.isEmpty
                ? Text(
                    context.tr('Noch keine Nachrichten.'),
                    style: theme.textTheme.bodySmall,
                  )
                : ListView(
                    key: const ValueKey('chat-list'),
                    reverse: true,
                    shrinkWrap: true,
                    children: [
                      for (final entry in entries)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(
                                  text: '${entry.name}: ',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: switch (game.teams[entry.teamId]) {
                                      final team? => Color(team.colorValue),
                                      null => null,
                                    },
                                  ),
                                ),
                                // Plain text: no Markdown, no links.
                                TextSpan(text: entry.text),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('chat-input'),
                  controller: controller,
                  enabled: open,
                  maxLength: maxChatLength,
                  maxLines: 1,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => onSend(),
                  decoration: InputDecoration(
                    isDense: true,
                    counterText: '',
                    hintText: open
                        ? context.tr('Nachricht an alle')
                        : context.tr('Chat ist während der Frage pausiert.'),
                  ),
                ),
              ),
              IconButton(
                key: const ValueKey('chat-send'),
                tooltip: context.tr('Senden'),
                onPressed: open ? onSend : null,
                icon: const Icon(Icons.send),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
