/// Live reactions (#106), the chat (#112) and the chat of the own team (#189)
/// on the player device, below the
/// game in `PlayerGameColumn` (so also in the preview).
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:url_launcher/url_launcher.dart';

import '../common/player_avatar.dart';
import '../common/quizmo_theme.dart';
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
  // One text per channel: what is written for the team never ends up in the
  // chat for everybody because the channel changed.
  final _text = TextEditingController();
  final _teamText = TextEditingController();
  final _focus = FocusNode(debugLabel: 'chat-input');

  /// The channel the player picked. It never changes by itself.
  bool _team = false;

  /// Messages (of both channels) already seen while the chat was open.
  int _seen = 0;

  static int _count(PlayerSessionState state) =>
      state.chat.length + state.teamChat.length;

  @override
  void initState() {
    super.initState();
    _settings.load();
    _seen = _count(widget.state);
  }

  @override
  void didUpdateWidget(SocialBar old) {
    super.didUpdateWidget(old);
    _announce(widget.state.chat, old.state.chat, 'Chat: {0}: {1}');
    _announce(widget.state.teamChat, old.state.teamChat, 'Team-Chat: {0}: {1}');
    final count = _count(widget.state);
    if (_settings.visible.value) {
      _seen = count;
      return;
    }
    // A full history drops its oldest message for a new one: same length,
    // still something to read.
    for (final (now, before) in [
      (widget.state.chat, old.state.chat),
      (widget.state.teamChat, old.state.teamChat),
    ]) {
      if (now.isNotEmpty &&
          now.length == before.length &&
          now.last != before.last) {
        _seen--;
      }
    }
    // The next quiz or another team starts with an empty chat.
    _seen = _seen.clamp(0, count);
  }

  /// Screen readers learn about new messages without moving the focus.
  void _announce(List<ChatEntry> chat, List<ChatEntry> before, String text) {
    if (!_settings.visible.value ||
        chat.isEmpty ||
        chat.last == before.lastOrNull ||
        chat.last.playerId == widget.state.playerId) {
      return;
    }
    SemanticsService.sendAnnouncement(
      View.of(context),
      context.tr(text, [chat.last.name, chat.last.text]),
      Directionality.of(context),
    );
  }

  @override
  void dispose() {
    _text.dispose();
    _teamText.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _send(PlayerSessionCubit cubit, {required bool toTeam}) {
    final field = toTeam ? _teamText : _text;
    if (cleanChatText(field.text).isEmpty) return;
    cubit.postChat(field.text, toTeam: toTeam);
    field.clear();
    // Keep typing without clicking into the field again (#130, #133).
    if (kIsWeb && SemanticsBinding.instance.semanticsEnabled) {
      // With a screen reader Enter cuts the browser's field off although it
      // keeps the focus. It only connects again when it is focused anew a
      // moment later; the next frame is too early.
      _focus.unfocus();
      Future<void>.delayed(const Duration(milliseconds: 50), () {
        if (mounted) _focus.requestFocus();
      });
    } else {
      _focus.requestFocus();
    }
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
    final hasTeam = game.teamChatOf(state.playerId) != null;
    // Without the chat for everybody only the team is left, and vice versa.
    final toTeam = hasTeam && (_team || !game.chatEnabled);
    final hasChat = game.chatEnabled || hasTeam;
    return ValueListenableBuilder<bool>(
      valueListenable: _settings.visible,
      builder: (context, showChat, _) =>
          !reactions &&
              !hasTeam &&
              !(game.chatEnabled && (showChat || !game.playersBusy))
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
                      if (hasChat)
                        IconButton(
                          key: const ValueKey('chat-toggle'),
                          tooltip: context.tr(
                            showChat ? 'Chat ausblenden' : 'Chat anzeigen',
                          ),
                          isSelected: showChat,
                          onPressed: () {
                            _seen = _count(state);
                            _settings.save(!showChat);
                          },
                          icon: Badge(
                            isLabelVisible: !showChat && _count(state) > _seen,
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
                if (hasTeam && game.chatEnabled && showChat)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: SegmentedButton<bool>(
                      key: const ValueKey('chat-channel'),
                      segments: [
                        ButtonSegment(
                          value: false,
                          icon: const Icon(Icons.public),
                          label: Text(context.tr('Alle')),
                        ),
                        ButtonSegment(
                          value: true,
                          icon: const Icon(Icons.lock_outline),
                          label: Text(context.tr('Nur mein Team')),
                        ),
                      ],
                      selected: {toTeam},
                      onSelectionChanged: (value) =>
                          setState(() => _team = value.single),
                    ),
                  ),
                if (hasChat && showChat)
                  _ChatPanel(
                    state: state,
                    toTeam: toTeam,
                    controller: toTeam ? _teamText : _text,
                    focusNode: _focus,
                    settings: _settings,
                    onSend: () => _send(cubit, toTeam: toTeam),
                  ),
              ],
            ),
    );
  }
}

class _ChatPanel extends StatelessWidget {
  const _ChatPanel({
    required this.state,
    required this.toTeam,
    required this.controller,
    required this.focusNode,
    required this.settings,
    required this.onSend,
  });

  final PlayerSessionState state;

  /// Shows and writes the chat of the own team (#189).
  final bool toTeam;
  final TextEditingController controller;
  final FocusNode focusNode;
  final ChatSettings settings;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final game = state.game!;
    final theme = Theme.of(context);
    final open = toTeam ? !game.recoveryPaused : game.chatOpen;
    final entries = (toTeam ? state.teamChat : state.chat).reversed
        .take(30)
        .toList();
    // The list never takes more than 60 % of the screen, whatever was stored.
    final screenLimit = MediaQuery.sizeOf(context).height * 0.6;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ValueListenableBuilder<double>(
            valueListenable: settings.height,
            builder: (context, _, _) =>
                _ChatResizeHandle(settings: settings, screenLimit: screenLimit),
          ),
          ValueListenableBuilder<double>(
            valueListenable: settings.height,
            builder: (context, height, child) => ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: height
                    .clamp(ChatSettings.minHeight, screenLimit)
                    .toDouble(),
              ),
              child: child,
            ),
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
                          child: _ChatLine(
                            entry: entry,
                            color: switch (game.teams[entry.teamId]) {
                              final team? => paintedTeamColor(
                                context,
                                team.colorValue,
                              ),
                              null => null,
                            },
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
                  focusNode: focusNode,
                  enabled: open,
                  maxLength: maxChatLength,
                  maxLines: 1,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => onSend(),
                  // Sending keeps the keyboard and the focus (#130, #133).
                  onEditingComplete: () {},
                  decoration: InputDecoration(
                    isDense: true,
                    counterText: '',
                    hintText: open && toTeam
                        ? context.tr('Nachricht an dein Team')
                        : open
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

/// Drag handle above the messages that changes the height of the list
/// (#134). Screen readers and keyboards use the increase/decrease actions
/// and the two buttons.
class _ChatResizeHandle extends StatelessWidget {
  const _ChatResizeHandle({required this.settings, required this.screenLimit});

  final ChatSettings settings;
  final double screenLimit;

  static const double _step = 60;

  double get _max => screenLimit < ChatSettings.minHeight
      ? ChatSettings.minHeight
      : screenLimit.clamp(ChatSettings.minHeight, ChatSettings.maxHeight);

  void _set(double value) =>
      settings.height.value = value.clamp(ChatSettings.minHeight, _max);

  void _store(double value) =>
      settings.saveHeight(value.clamp(ChatSettings.minHeight, _max));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final height = settings.height.value;
    return Semantics(
      label: context.tr('Höhe des Chats'),
      value: '${height.round()}',
      increasedValue:
          '${(height + _step).clamp(ChatSettings.minHeight, _max).round()}',
      decreasedValue:
          '${(height - _step).clamp(ChatSettings.minHeight, _max).round()}',
      onIncrease: () => _store(height + _step),
      onDecrease: () => _store(height - _step),
      child: Row(
        children: [
          IconButton(
            key: const ValueKey('chat-smaller'),
            tooltip: context.tr('Chat kleiner'),
            visualDensity: VisualDensity.compact,
            onPressed: () => _store(settings.height.value - _step),
            icon: const Icon(Icons.unfold_less),
          ),
          Expanded(
            child: MouseRegion(
              cursor: SystemMouseCursors.resizeRow,
              child: GestureDetector(
                key: const ValueKey('chat-resize'),
                behavior: HitTestBehavior.opaque,
                // The handle sits above the list: dragging up makes it higher.
                onVerticalDragUpdate: (details) =>
                    _set(settings.height.value - details.delta.dy),
                onVerticalDragEnd: (_) => _store(settings.height.value),
                child: ExcludeSemantics(
                  child: SizedBox(
                    height: 24,
                    child: Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: theme.colorScheme.outline,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            key: const ValueKey('chat-larger'),
            tooltip: context.tr('Chat größer'),
            visualDensity: VisualDensity.compact,
            onPressed: () => _store(settings.height.value + _step),
            icon: const Icon(Icons.unfold_more),
          ),
        ],
      ),
    );
  }
}

/// One chat message: plain text, `http(s)` links open after a question
/// that shows the full address (#130), because they come from other
/// players.
class _ChatLine extends StatefulWidget {
  const _ChatLine({required this.entry, required this.color});

  final ChatEntry entry;
  final Color? color;

  @override
  State<_ChatLine> createState() => _ChatLineState();
}

class _ChatLineState extends State<_ChatLine> {
  final _recognizers = <TapGestureRecognizer>[];

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  Future<void> _open(Uri uri) async {
    final go = await confirmChatLink(context, uri);
    if (go != true) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  TapGestureRecognizer _tap(Uri uri) {
    final recognizer = TapGestureRecognizer()..onTap = () => _open(uri);
    _recognizers.add(recognizer);
    return recognizer;
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();
    final theme = Theme.of(context);
    final entry = widget.entry;
    return Text.rich(
      TextSpan(
        children: [
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: PlayerAvatar(entry.playerId, size: 20, gap: QuizmoSpace.xs),
          ),
          TextSpan(
            text: '${entry.name}: ',
            style: TextStyle(fontWeight: FontWeight.w700, color: widget.color),
          ),
          // Plain text, no Markdown; only links are marked.
          for (final run in chatRuns(entry.text))
            if (run.uri case final uri?)
              TextSpan(
                text: run.text,
                style: TextStyle(
                  color: theme.colorScheme.primary,
                  decoration: TextDecoration.underline,
                ),
                semanticsLabel: context.tr('Link {0}', [run.text]),
                recognizer: _tap(uri),
              )
            else
              TextSpan(text: run.text),
        ],
      ),
    );
  }
}

/// Asks before a link from the chat (or another one, see [explanation])
/// opens and shows its full address.
Future<bool?> confirmChatLink(
  BuildContext context,
  Uri uri, {
  String explanation = 'Der Link stammt aus dem Chat. Öffne ihn nur, wenn du der Adresse vertraust.',
}) => showDialog<bool>(
  context: context,
  builder: (context) => AlertDialog(
    title: Text(context.tr('Link öffnen?')),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(context.tr(explanation)),
        const SizedBox(height: 8),
        SelectableText(
          uri.toString(),
          key: const ValueKey('chat-link-address'),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: Text(context.tr('Abbrechen')),
      ),
      FilledButton(
        key: const ValueKey('chat-link-open'),
        onPressed: () => Navigator.pop(context, true),
        child: Text(context.tr('Öffnen')),
      ),
    ],
  ),
);
