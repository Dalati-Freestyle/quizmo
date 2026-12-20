/// Host controls of live reactions (#106) and the chat (#112), part of the
/// shared players section (dashboard and preview).
library;

import 'package:material_ui/material_ui.dart';

import '../../core/engine/quiz_engine_bloc.dart';
import '../../core/models/models.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import '../memes/meme_look.dart';

class SocialHostControls extends StatelessWidget {
  const SocialHostControls({
    required this.game,
    required this.engine,
    super.key,
  });

  final GameState game;
  final QuizEngineBloc engine;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: QuizmoSpace.sm),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: ExpansionTile(
          key: const ValueKey('social-host-controls'),
          // A card of its own below the panel: same surface, same inset.
          tilePadding: const EdgeInsets.symmetric(horizontal: QuizmoSpace.lg),
          childrenPadding: const EdgeInsets.fromLTRB(
            QuizmoSpace.lg,
            0,
            QuizmoSpace.lg,
            QuizmoSpace.lg,
          ),
          shape: const Border(),
          collapsedShape: const Border(),
          title: Text(context.tr('Reaktionen und Chat')),
          subtitle: Text(
            game.chatOpen
                ? context.tr('Chat offen')
                : game.chatEnabled
                ? context.tr('Chat pausiert, solange gespielt wird')
                : context.tr('Chat aus'),
          ),
          children: [
            DropdownButtonFormField<ReactionPolicy>(
              key: const ValueKey('reaction-policy'),
              initialValue: game.reactionPolicy,
              decoration: InputDecoration(
                labelText: context.tr('Live-Reaktionen der Spielenden'),
              ),
              items: [
                DropdownMenuItem(
                  value: ReactionPolicy.off,
                  child: Text(context.tr('Aus')),
                ),
                DropdownMenuItem(
                  value: ReactionPolicy.betweenQuestions,
                  child: Text(context.tr('Nur zwischen den Fragen')),
                ),
                DropdownMenuItem(
                  value: ReactionPolicy.always,
                  child: Text(context.tr('Immer (anonym)')),
                ),
              ],
              onChanged: (policy) {
                if (policy != null) engine.add(SetReactionPolicyEvent(policy));
              },
            ),
            SwitchListTile(
              key: const ValueKey('chat-enabled'),
              contentPadding: EdgeInsets.zero,
              title: Text(context.tr('Chat für Spielende')),
              subtitle: Text(
                context.tr(
                  'Nur offen, wenn niemand antworten, buzzern, ein Feld wählen oder setzen muss.',
                ),
              ),
              value: game.chatEnabled,
              onChanged: (value) =>
                  engine.add(SetChatSettingsEvent(enabled: value)),
            ),
            SwitchListTile(
              key: const ValueKey('chat-on-tv'),
              contentPadding: EdgeInsets.zero,
              title: Text(context.tr('Letzte Nachrichten auf dem TV zeigen')),
              value: game.chatOnTv,
              onChanged: game.chatEnabled
                  ? (value) => engine.add(SetChatSettingsEvent(onTv: value))
                  : null,
            ),
            if (game.mode is TeamMode && game.meme == null)
              SwitchListTile(
                key: const ValueKey('team-chat-enabled'),
                contentPadding: EdgeInsets.zero,
                title: Text(context.tr('Team-Chat')),
                subtitle: Text(
                  context.tr(
                    'Jedes Team kann sich absprechen, auch während der Frage. Nur das Team liest mit, auch du nicht.',
                  ),
                ),
                value: game.teamChat,
                onChanged: (value) =>
                    engine.add(SetChatSettingsEvent(teams: value)),
              ),
            SwitchListTile(
              key: const ValueKey('tv-light'),
              contentPadding: EdgeInsets.zero,
              title: Text(context.tr('TV hell')),
              subtitle: Text(
                context.tr(
                  'Für helle Räume. Aus ist der TV dunkel; Stile mit nur einer Helligkeit bleiben, wie sie sind.',
                ),
              ),
              value: game.tvLight,
              onChanged: (value) => engine.add(SetTvLightEvent(value)),
            ),
            DropdownButtonFormField<ColorVision>(
              key: const ValueKey('tv-color-vision'),
              initialValue: game.tvColorVision,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: context.tr('Farbsehen auf dem TV'),
                helperText: context.tr(
                  'Team- und Statusfarben, die alle im Raum unterscheiden können.',
                ),
                helperMaxLines: 2,
              ),
              items: [
                for (final vision in ColorVision.values)
                  DropdownMenuItem(
                    value: vision,
                    child: Text(context.tr(vision.labelKey)),
                  ),
              ],
              onChanged: (vision) {
                if (vision != null) engine.add(SetTvColorVisionEvent(vision));
              },
            ),
            SwitchListTile(
              key: const ValueKey('tv-sounds'),
              contentPadding: EdgeInsets.zero,
              title: Text(context.tr('Töne')),
              subtitle: Text(
                context.tr(
                  'Kurze Töne auf allen Geräten bei Fragestart, Countdown, Auflösung, Buzzer und Sieg. Jedes Gerät kann sie in seinen Einstellungen stumm schalten.',
                ),
              ),
              value: game.tvSounds,
              onChanged: (value) => engine.add(SetTvSoundsEvent(value)),
            ),
            SwitchListTile(
              key: const ValueKey('show-awards'),
              contentPadding: EdgeInsets.zero,
              title: Text(context.tr('Awards am Ende zeigen')),
              subtitle: Text(
                context.tr(
                  'Kurze Auszeichnungen aus dem Spiel, zum Beispiel für den schnellsten Buzzer oder die längste Serie.',
                ),
              ),
              value: game.showAwards,
              onChanged: (value) => engine.add(SetShowAwardsEvent(value)),
            ),
            // The style of the session (#149); a Meme-Party picks it in its
            // own settings, the same event either way.
            if (game.meme == null)
              ExpansionTile(
                key: const ValueKey('session-style'),
                tilePadding: EdgeInsets.zero,
                title: Text(
                  context.tr('Stil für Spieler und TV: {0}', [
                    context.tr(memeSkinFor(game.lookStyle).label),
                  ]),
                ),
                subtitle: Text(
                  context.tr(
                    'Der TV folgt ihm; jedes Gerät kann in seinen Einstellungen einen eigenen wählen.',
                  ),
                ),
                childrenPadding: const EdgeInsets.only(bottom: QuizmoSpace.md),
                children: [
                  LookStylePicker(
                    keyPrefix: 'session-style',
                    selected: game.lookStyle,
                    onChanged: (style) => engine.add(
                      SetLookStyleEvent(style ?? LookStyle.quizStandard),
                    ),
                  ),
                ],
              ),
            StreamBuilder<List<ChatEntry>>(
              stream: engine.social.chatChanges,
              initialData: engine.social.chat,
              builder: (context, snapshot) {
                final entries = (snapshot.data ?? const <ChatEntry>[]).reversed
                    .take(20)
                    .toList();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (entries.isEmpty)
                      Text(
                        context.tr('Noch keine Nachrichten.'),
                        style: theme.textTheme.bodySmall,
                      ),
                    for (final entry in entries)
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${entry.name}: ${entry.text}',
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          IconButton(
                            tooltip: context.tr('Nachricht löschen'),
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () =>
                                engine.add(DeleteChatEvent(entry.id)),
                          ),
                          IconButton(
                            tooltip: context.tr('{0} stummschalten', [
                              entry.name,
                            ]),
                            icon: const Icon(Icons.voice_over_off),
                            onPressed: () => engine.add(
                              MutePlayerEvent(entry.playerId, muted: true),
                            ),
                          ),
                        ],
                      ),
                  ],
                );
              },
            ),
            for (final id in game.mutedPlayerIds)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      context.tr('{0} ist stummgeschaltet', [
                        game.players[id]?.name ?? id,
                      ]),
                    ),
                  ),
                  TextButton(
                    onPressed: () =>
                        engine.add(MutePlayerEvent(id, muted: false)),
                    child: Text(context.tr('Wieder erlauben')),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
