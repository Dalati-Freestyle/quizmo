/// Panels of the quizmaster dashboard.
library;

import '../common/category_slides_warning.dart';
import '../common/answer_countdown.dart';
import '../common/hint_views.dart';
import '../common/reveal_media.dart';
import '../common/question_media_view.dart';

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../backend/server_contract.dart';
import '../../core/engine/quiz_engine_bloc.dart';
import '../../core/models/models.dart';
import '../../core/sync/clock.dart';
import '../common/adaptive_layout.dart';
import '../common/jeopardy_board_view.dart';
import 'host_server_cubit.dart';
import 'round_info_cards.dart';
import 'grading_dialog.dart';
import 'team_admin.dart';
import '../common/media_playback.dart';
import '../common/quiz_markdown.dart';

/// Start/stop control and reachability information of the embedded server.
class ServerControlPanel extends StatelessWidget {
  /// Creates the server panel.
  const ServerControlPanel({
    required this.state,
    required this.onStart,
    required this.onStop,
    required this.connectedPlayers,
    this.onOpenTvPreview,
    super.key,
  });

  /// Current server lifecycle state.
  final HostServerState state;

  /// Starts the server on the configured port.
  final VoidCallback onStart;

  /// Stops the server.
  final VoidCallback onStop;

  /// Number of joined players, rendered next to the endpoint.
  final int connectedPlayers;

  /// Opens the spectator (TV) screen in a full-screen preview on this device.
  ///
  /// Handy to cast the host screen itself, for example with a cable or
  /// "Cast screen"; the preview is the same view a TV browser would show.
  final VoidCallback? onOpenTvPreview;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final endpoint = state.endpoint;

    return PanelCard(
      title: kIsWeb
          ? context.tr("Internet hosting")
          : context.tr("Embedded server"),
      icon: Icons.dns_outlined,
      trailing: _StatusDot(status: state.status),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!state.isSupported)
            EmptyHint(
              context.tr(
                "Hosting needs a dart:io platform. Run this build on Android, iOS, macOS, Windows or Linux.",
              ),
              icon: Icons.block,
            )
          else ...[
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: state.status == HostServerStatus.running
                        ? onStop
                        : onStart,
                    icon: Icon(
                      state.status == HostServerStatus.running
                          ? Icons.stop
                          : Icons.play_arrow,
                    ),
                    label: Text(switch (state.status) {
                      HostServerStatus.running => context.tr("Stop server"),
                      HostServerStatus.starting => 'Starting…',
                      HostServerStatus.failed => context.tr("Retry"),
                      HostServerStatus.stopped => context.tr("Start server"),
                    }),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (endpoint != null) ...[
              _CopyableUri(
                label: endpoint.publicUri == null
                    ? 'LAN'
                    : context.tr("Invitation"),
                uri: endpoint.lanUri,
              ),
              _CopyableUri(
                label: context.tr("This device"),
                uri: endpoint.loopbackUri,
              ),
              _CopyableUri(
                label: context.tr("TV screen"),
                uri: endpoint.lanTvUri,
              ),
              InfoRow(label: context.tr("Port"), value: '${endpoint.port}'),
              InfoRow(
                label: context.tr("Joined players"),
                value: '$connectedPlayers',
              ),
              _AlternativeAddresses(endpoint: endpoint),
              const SizedBox(height: 8),
              if (endpoint.publicUri == null)
                _WebClientHint(
                  isServed: state.servesWebClient,
                  outdatedVersion: state.outdatedWebClientVersion,
                ),
              const SizedBox(height: 8),
              if (endpoint.publicUri == null)
                _TvScreenHint(isServed: state.servesWebClient),
              if (endpoint.publicUri != null)
                Text(
                  context.tr(
                    "Share the invitation or TV link. Keep this tab open and this device awake while hosting.",
                  ),
                ),
              if (onOpenTvPreview != null) ...[
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: onOpenTvPreview,
                  icon: const Icon(Icons.tv),
                  label: Text(context.tr("Open TV screen preview")),
                ),
              ],
            ] else
              InfoRow(label: context.tr("Port"), value: '${state.port}'),
            if (state.error case final error?) ...[
              const SizedBox(height: 8),
              Text(
                context.tr(error),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

/// Offers the runner-up addresses when a device has more than one.
///
/// The announced address is the best *guess* — a phone on Wi-Fi and mobile data
/// reports several, and a VPN or a second network card can still outrank the
/// right one. Showing the alternatives turns a dead-end
/// `ERR_CONNECTION_TIMED_OUT` into a one-tap retry.
class _AlternativeAddresses extends StatelessWidget {
  const _AlternativeAddresses({required this.endpoint});

  final ServerEndpoint endpoint;

  @override
  Widget build(BuildContext context) {
    final alternatives = endpoint.joinableAddresses
        .where((address) => address != endpoint.lanAddress)
        .toList();
    if (alternatives.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.tr("If the LAN address times out, try:"),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final address in alternatives)
                ActionChip(
                  visualDensity: VisualDensity.compact,
                  avatar: const Icon(Icons.content_copy, size: 14),
                  label: Text('$address:${endpoint.port}'),
                  onPressed: () => Clipboard.setData(
                    ClipboardData(text: endpoint.uriFor(address).toString()),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Tells the host whether guests can join straight from a browser.
///
/// The player client is bundled into the app by
/// `dart run tool/bundle_web_client.dart`; without it the host is API-only and
/// guests need the Quizmo app.
class _WebClientHint extends StatelessWidget {
  const _WebClientHint({required this.isServed, this.outdatedVersion});

  final bool isServed;

  /// Version of a stale packed player, see
  /// [HostServerState.outdatedWebClientVersion].
  final String? outdatedVersion;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final outdated = isServed ? outdatedVersion : null;
    final colour = outdated != null
        ? theme.colorScheme.error
        : isServed
        ? theme.colorScheme.primary
        : theme.colorScheme.onSurfaceVariant;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          outdated != null
              ? Icons.warning_amber
              : isServed
              ? Icons.public
              : Icons.public_off,
          size: 16,
          color: colour,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            outdated != null
                ? context.tr(
                    "The hosted web player is outdated ({0}). TV screens and browser players miss newer features. Run `dart run tool/bundle_web_client.dart` and rebuild the host.",
                    [outdated],
                  )
                : isServed
                ? context.tr(
                    "Web player is hosted — guests can just open the LAN address in a browser.",
                  )
                : context.tr(
                    "Web player not bundled. Guests need the app, or run `dart run tool/bundle_web_client.dart` and rebuild.",
                  ),
            style: theme.textTheme.bodySmall?.copyWith(color: colour),
          ),
        ),
      ],
    );
  }
}

/// Explains how to put the spectator screen on a TV.
///
/// The TV screen is a route of the bundled web player (`/tv`), so it needs the
/// same bundle as web guests. Anything that can open a URL can show it.
class _TvScreenHint extends StatelessWidget {
  const _TvScreenHint({required this.isServed});

  final bool isServed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colour = isServed
        ? theme.colorScheme.primary
        : theme.colorScheme.onSurfaceVariant;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.tv, size: 16, color: colour),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            isServed
                ? context.tr(
                    "TV screen: open the link above in the browser of a smart TV or streaming stick, or cast a Chrome tab showing it. It never shows solutions before the reveal.",
                  )
                : context.tr(
                    "TV screen needs the bundled web player (see above).",
                  ),
            style: theme.textTheme.bodySmall?.copyWith(color: colour),
          ),
        ),
      ],
    );
  }
}

class _CopyableUri extends StatelessWidget {
  const _CopyableUri({required this.label, required this.uri});

  final String label;
  final Uri uri;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () async {
        await Clipboard.setData(ClipboardData(text: uri.toString()));
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.tr("Copied {0}", [uri]))),
          );
        }
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        child: Row(
          children: [
            Text(label, style: theme.textTheme.bodySmall),
            const Spacer(),
            Flexible(
              child: Text(
                uri.toString(),
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Icon(Icons.copy, size: 13, color: theme.colorScheme.outline),
          ],
        ),
      ),
    );
  }
}

class _StatusDot extends StatelessWidget {
  const _StatusDot({required this.status});

  final HostServerStatus status;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (color, label) = switch (status) {
      HostServerStatus.running => (Colors.green, 'live'),
      HostServerStatus.starting => (scheme.tertiary, context.tr("starting")),
      HostServerStatus.failed => (scheme.error, context.tr("failed")),
      HostServerStatus.stopped => (scheme.outline, context.tr("stopped")),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(label, style: Theme.of(context).textTheme.labelSmall),
      ],
    );
  }
}

/// Roster with per player clock quality and team assignment.
class PlayersPanel extends StatelessWidget {
  /// Creates the roster panel.
  const PlayersPanel({
    required this.game,
    required this.onAssignTeam,
    this.onKick,
    this.onBan,
    this.onMerge,
    this.onSetOrder,
    this.onSetTeamPolicy,
    this.teamAdmin,
    this.connectionsAvailable = true,
    super.key,
  });

  /// Team and player administration (#79); hidden when `null`.
  final TeamAdminActions? teamAdmin;

  /// Current session snapshot.
  final GameState game;

  /// Switches what players may do with teams (#78); hidden when `null`.
  final void Function({bool? allowTeamRename, bool? allowTeamCreation})?
  onSetTeamPolicy;

  /// Moves a player into a team, or clears the assignment with `null`.
  final void Function(String playerId, String? teamId) onAssignTeam;
  final ValueChanged<String>? onKick;
  final ValueChanged<String>? onBan;
  final void Function(String source, String target)? onMerge;
  final ValueChanged<List<String>>? onSetOrder;
  final bool connectionsAvailable;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final players = game.orderedPlayerIds
        .map((id) => game.players[id]!)
        .toList();

    return PanelCard(
      trailing: onSetOrder != null && players.length > 1
          ? IconButton(
              tooltip: context.tr("Spieler-Reihenfolge festlegen"),
              icon: const Icon(Icons.sort),
              onPressed: () async {
                final ids = await showJeopardyOrderDialog(
                  context,
                  game,
                  playersOnly: true,
                );
                if (ids != null) onSetOrder!(ids);
              },
            )
          : null,
      title: context.tr("Players ({0} online)", [
        connectionsAvailable ? game.connectedPlayers.length : 0,
      ]),
      icon: Icons.groups_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (onSetTeamPolicy case final setPolicy?) ...[
            SwitchListTile(
              key: const ValueKey('allow-team-rename'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(context.tr("Teams dürfen ihren Namen ändern")),
              subtitle: Text(
                context.tr(
                  "Höchstens alle 30 Sekunden und nicht, solange Antworten offen sind.",
                ),
              ),
              value: game.allowTeamRename,
              onChanged: (value) => setPolicy(allowTeamRename: value),
            ),
            SwitchListTile(
              key: const ValueKey('allow-team-creation'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(context.tr("Spieler dürfen neue Teams erstellen")),
              value: game.allowTeamCreation,
              onChanged: (value) => setPolicy(allowTeamCreation: value),
            ),
            const Divider(),
          ],
          if (teamAdmin case final admin?) ...[
            TeamAdminList(game: game, actions: admin),
            const Divider(),
          ],
          if (players.isEmpty)
            EmptyHint(
              context.tr("Waiting for clients. Share the LAN address above."),
              icon: Icons.hourglass_empty,
            )
          else
            Column(
              children: [
                for (final player in players)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        // Icon and colour, so the state never depends on
                        // colour alone (#12); the text below repeats it.
                        Icon(
                          connectionsAvailable && player.isConnected
                              ? Icons.wifi
                              : Icons.wifi_off,
                          size: 16,
                          color: connectionsAvailable && player.isConnected
                              ? Colors.green
                              : theme.colorScheme.outline,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                player.name,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                context.tr(
                                  !connectionsAvailable
                                      ? 'Not connected'
                                      : player.isConnected
                                      ? 'Connected to the host'
                                      : 'Disconnected. Waiting for the player to reconnect.',
                                ),
                                style: theme.textTheme.labelSmall,
                              ),
                              if (game.round.hasSubmitted(player.id))
                                Text(
                                  context.tr(
                                    'The host accepted your submission.',
                                  ),
                                  style: theme.textTheme.labelSmall,
                                ),
                              Text(
                                player.isClockSynced
                                    ? context.tr("rtt {0} · offset {1}", [
                                        formatMicrosAsMillis(
                                          player.roundTripMicros,
                                        ),
                                        formatSignedMicrosAsMillis(
                                          player.clockOffsetMicros,
                                        ),
                                      ])
                                    : context.tr("clock not synced yet"),
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: theme.colorScheme.outline,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        _TeamPicker(
                          teams: game.teams.values.toList(growable: false),
                          selectedTeamId: player.teamId,
                          onChanged: (teamId) =>
                              onAssignTeam(player.id, teamId),
                        ),
                        PopupMenuButton<String>(
                          tooltip: context.tr("Spieler verwalten"),
                          onSelected: (action) async {
                            if (action == 'rename') {
                              final name = await showDisplayNameDialog(
                                context,
                                title: context.tr("Spieler umbenennen"),
                                label: context.tr("Name"),
                                initial: player.name,
                              );
                              if (name != null) {
                                teamAdmin?.onRenamePlayer(player.id, name);
                              }
                            } else if (action == 'kick') {
                              onKick?.call(player.id);
                            } else if (action == 'ban') {
                              onBan?.call(player.id);
                            } else {
                              onMerge?.call(player.id, action);
                            }
                          },
                          itemBuilder: (_) => [
                            if (teamAdmin != null)
                              PopupMenuItem(
                                value: 'rename',
                                child: Text(context.tr("Umbenennen")),
                              ),
                            if (onKick != null)
                              PopupMenuItem(
                                value: 'kick',
                                child: Text(
                                  context.tr("Remove (new admission allowed)"),
                                ),
                              ),
                            if (onBan != null)
                              PopupMenuItem(
                                value: 'ban',
                                child: Text(context.tr("Ban for this session")),
                              ),
                            if (!player.isConnected && onMerge != null)
                              for (final target in game.connectedPlayers)
                                PopupMenuItem(
                                  value: target.id,
                                  child: Text(
                                    context.tr(
                                      "Mit {0} zusammenführen (+{1} Punkte)",
                                      [
                                        target.name,
                                        game.scores.scoreOf(player.id),
                                      ],
                                    ),
                                  ),
                                ),
                          ],
                        ),
                      ],
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _TeamPicker extends StatelessWidget {
  const _TeamPicker({
    required this.teams,
    required this.selectedTeamId,
    required this.onChanged,
  });

  final List<Team> teams;
  final String? selectedTeamId;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    if (teams.isEmpty) return const SizedBox.shrink();
    return DropdownButtonHideUnderline(
      child: DropdownButton<String?>(
        value: selectedTeamId,
        isDense: true,
        hint: Text(context.tr("Solo"), style: TextStyle(fontSize: 12)),
        items: [
          DropdownMenuItem<String?>(
            child: Text(context.tr("Solo"), style: TextStyle(fontSize: 12)),
          ),
          for (final team in teams)
            DropdownMenuItem<String?>(
              value: team.id,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: Color(team.colorValue),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(team.name, style: const TextStyle(fontSize: 12)),
                ],
              ),
            ),
        ],
        onChanged: onChanged,
      ),
    );
  }
}

/// The question bank with per question start buttons.
class QuestionBankPanel extends StatelessWidget {
  /// Creates the question bank panel.
  const QuestionBankPanel({
    required this.game,
    required this.canStart,
    required this.onStart,
    this.onShowSlide,
    this.onHideSlide,
    super.key,
  });

  /// Shows an interstitial slide on the TV and the player devices.
  final ValueChanged<String>? onShowSlide;

  /// Hides the slide on stage.
  final VoidCallback? onHideSlide;

  /// Current session snapshot.
  final GameState game;

  /// Whether a new round may be opened right now.
  final bool canStart;

  /// Opens the round for the given question id.
  final ValueChanged<String> onStart;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PanelCard(
      title: context.tr("Question bank"),
      icon: Icons.library_books_outlined,
      child: Column(
        children: [
          for (final item in interleaveSlides(
            game.questionBank,
            game.slides,
            (question) => question.id,
          ))
            if (item case final InfoSlide slide)
              SlideControlRow(
                game: game,
                slide: slide,
                onShow: onShowSlide,
                onHide: onHideSlide,
              )
            else if (item case final Question question)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Icon(
                      switch (question) {
                        MultipleChoiceQuestion() => Icons.checklist,
                        BuzzerQuestion() => Icons.bolt,
                        ShortAnswerQuestion() => Icons.text_fields,
                        OrderingQuestion() => Icons.sort,
                        MatchingQuestion() => Icons.compare_arrows,
                        EstimationQuestion() => Icons.numbers,
                        TrueFalseQuestion() => Icons.rule,
                        LocationQuestion() => Icons.place_outlined,
                        ImagePinQuestion() => Icons.ads_click,
                        CreativeQuestion() => Icons.brush_outlined,
                      },
                      size: 16,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            markdownToPlain(question.prompt),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              decoration:
                                  game.completedQuestionIds.contains(
                                    question.id,
                                  )
                                  ? TextDecoration.lineThrough
                                  : null,
                            ),
                          ),
                          Text(
                            game.poker == null
                                ? '${context.tr(question.kindLabel)} · ${context.tr(question.scoringRule.label)}'
                                : context.tr("{0} · Teameinsatz in Chips", [
                                    context.tr(question.kindLabel),
                                  ]),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.outline,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: canStart ? () => onStart(question.id) : null,
                      child: Text(context.tr("Start")),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}

/// One interstitial slide in the host's list, with show/hide controls.
class SlideControlRow extends StatelessWidget {
  /// Creates the row for [slide].
  const SlideControlRow({
    required this.game,
    required this.slide,
    this.onShow,
    this.onHide,
    super.key,
  });

  final GameState game;
  final InfoSlide slide;
  final ValueChanged<String>? onShow;
  final VoidCallback? onHide;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final active = game.activeSlide?.id == slide.id;
    final running =
        game.round.question != null &&
        game.round.status != RoundStatus.revealed;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(
            Icons.slideshow_outlined,
            size: 16,
            color: theme.colorScheme.tertiary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  slide.title.trim().isEmpty
                      ? markdownToPlain(slide.text)
                      : slide.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  active
                      ? context.tr("Zwischenfolie · wird gezeigt")
                      : game.shownSlideIds.contains(slide.id)
                      ? context.tr("Zwischenfolie · schon gezeigt")
                      : context.tr("Zwischenfolie"),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.outline,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (active)
            TextButton(onPressed: onHide, child: Text(context.tr("Ausblenden")))
          else
            TextButton(
              onPressed: running || onShow == null
                  ? null
                  : () => onShow!(slide.id),
              child: Text(context.tr("Zeigen")),
            ),
        ],
      ),
    );
  }
}

/// The Jeopardy board of a hosted session.
///
/// The quizmaster clicks the cell the picking team asked for. A Daily Double
/// does not open its question right away: the panel first asks for the wager.
class JeopardyBoardPanel extends StatelessWidget {
  /// Creates the board panel.
  const JeopardyBoardPanel({
    required this.game,
    required this.jeopardy,
    required this.canPick,
    required this.maxWager,
    required this.onSelect,
    required this.onPlaceWager,
    required this.onSetTurn,
    this.onSetOrder,
    super.key,
  });

  /// Current session snapshot.
  final GameState game;

  /// The board bookkeeping of [game].
  final JeopardyState jeopardy;

  /// Whether a cell may be picked right now.
  final bool canPick;

  /// Highest wager the picking team may place on a Daily Double.
  final int maxWager;

  /// Opens the cell of the given question id.
  final ValueChanged<String> onSelect;

  /// Fixes the wager of the pending Daily Double.
  final ValueChanged<int> onPlaceWager;

  /// Hands the next pick to the given team id.
  final ValueChanged<String> onSetTurn;
  final ValueChanged<List<String>>? onSetOrder;
  Future<void> _editOrder(BuildContext context) async {
    final order = await showJeopardyOrderDialog(context, game);
    if (order != null) onSetOrder?.call(order);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final picker = game.participantName(jeopardy.currentTeamId);
    final pending = jeopardy.pendingDailyDoubleId;

    return PanelCard(
      title: context.tr("Jeopardy board"),
      icon: Icons.grid_view,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (game.participantIds.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                children: [
                  Text(
                    context.tr("Picks next:"),
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final id in game.selectionOrder)
                          ChoiceChip(
                            visualDensity: VisualDensity.compact,
                            label: Text(game.participantName(id) ?? id),
                            selected: id == jeopardy.currentTeamId,
                            onSelected: canPick && pending == null
                                ? (_) => onSetTurn(id)
                                : null,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          if (onSetOrder != null && game.participantIds.length > 1)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: OutlinedButton.icon(
                onPressed: canPick && pending == null
                    ? () => _editOrder(context)
                    : null,
                icon: const Icon(Icons.sort),
                label: Text(context.tr("Zugreihenfolge festlegen")),
              ),
            ),
          if (pending != null)
            _WagerForm(
              key: ValueKey(pending),
              teamName: picker,
              maxWager: maxWager,
              onPlace: onPlaceWager,
            ),
          JeopardyBoardView(
            board: jeopardy.board,
            completedQuestionIds: game.completedQuestionIds,
            winners: game.questionWinners,
            showDailyDoubles: true,
            highlightQuestionId: pending,
            onSelect: canPick && pending == null ? onSelect : null,
          ),
          const SizedBox(height: 8),
          Text(
            canPick
                ? context.tr(
                    "Das Team am Zug kann selbst ein Feld auswählen. Stars mark Daily Doubles — only you can see them.",
                  )
                : context.tr(
                    "Finish the current question to pick the next cell.",
                  ),
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.outline,
            ),
          ),
        ],
      ),
    );
  }
}

Future<List<String>?> showJeopardyOrderDialog(
  BuildContext context,
  GameState game, {
  bool playersOnly = false,
}) {
  final order = [
    ...(playersOnly ? game.orderedPlayerIds : game.selectionOrder),
  ];
  return showDialog<List<String>>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text(
          playersOnly
              ? context.tr("Spieler-Reihenfolge")
              : context.tr("Zugreihenfolge"),
        ),
        content: SizedBox(
          width: 420,
          height: 320,
          child: ListView(
            children: [
              for (final (index, id) in order.indexed)
                ListTile(
                  title: Text(
                    '${index + 1}. ${playersOnly ? game.players[id]!.name : game.participantName(id)}',
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: context.tr("Nach oben"),
                        icon: const Icon(Icons.arrow_upward),
                        onPressed: index == 0
                            ? null
                            : () => setState(() {
                                order.removeAt(index);
                                order.insert(index - 1, id);
                              }),
                      ),
                      IconButton(
                        tooltip: context.tr("Nach unten"),
                        icon: const Icon(Icons.arrow_downward),
                        onPressed: index == order.length - 1
                            ? null
                            : () => setState(() {
                                order.removeAt(index);
                                order.insert(index + 1, id);
                              }),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.tr("Abbrechen")),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, order),
            child: Text(context.tr('Übernehmen')),
          ),
        ],
      ),
    ),
  );
}

class _WagerForm extends StatefulWidget {
  const _WagerForm({
    required this.teamName,
    required this.maxWager,
    required this.onPlace,
    super.key,
  });

  final String? teamName;
  final int maxWager;
  final ValueChanged<int> onPlace;

  @override
  State<_WagerForm> createState() => _WagerFormState();
}

class _WagerFormState extends State<_WagerForm> {
  late final TextEditingController _controller = TextEditingController(
    text: '${widget.maxWager}',
  );
  String? _error;

  @override
  void didUpdateWidget(_WagerForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.maxWager != widget.maxWager) {
      _controller.text = '${widget.maxWager}';
      _error = null;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final wager = int.tryParse(_controller.text.trim());
    if (wager == null || wager < 1 || wager > widget.maxWager) {
      setState(
        () => _error = context.tr("Enter a wager between 1 and {0}.", [
          widget.maxWager,
        ]),
      );
      return;
    }
    setState(() => _error = null);
    widget.onPlace(wager);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.tertiaryContainer.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.star, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  context.tr("Daily Double! {0} places a wager.", [
                    widget.teamName ?? context.tr('The picking team'),
                  ]),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    isDense: true,
                    labelText: context.tr("Wager (max {0})", [widget.maxWager]),
                    errorText: _error,
                  ),
                  onSubmitted: (_) => _submit(),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _submit,
                child: Text(context.tr("Open question")),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Live view of the running round, including the latency adjusted buzzer race.
class LiveRoundPanel extends StatelessWidget {
  /// Creates the live round panel.
  const LiveRoundPanel({
    required this.state,
    required this.onJudge,
    required this.onReveal,
    required this.onLock,
    required this.onNext,
    required this.onCloseRound,
    this.onFinish,
    this.onFinishEarly,
    this.onReopenBuzzer,
    this.onReopenBuzzerForAll,
    this.onEndRound,
    this.onJudgeBuzzer,
    this.onSetVerbalAnswers,
    this.onSetCategorySlides,
    this.onShowHint,
    this.onTakeBackHint,
    this.onShowRevealMedia,
    this.onSkipCountdown,
    this.hostNowMicros,
    super.key,
  });

  /// Closes the answers before the countdown of the teams ends.
  final VoidCallback? onSkipCountdown;

  /// Host clock of the countdown.
  final int Function()? hostNowMicros;

  /// Shows the next hint of the question on stage.
  final ValueChanged<ShowHintEvent>? onShowHint;

  /// Takes back the hint shown last.
  final ValueChanged<TakeBackHintEvent>? onTakeBackHint;

  /// Switches the TV (and this view) between solution and question media.
  final ValueChanged<ShowRevealMediaEvent>? onShowRevealMedia;

  /// Switches the verbal answer mode; `null` hides the switch.
  final ValueChanged<bool>? onSetVerbalAnswers;

  /// Switches "category slide before every question"; `null` hides it.
  final ValueChanged<bool>? onSetCategorySlides;

  /// The host switch "category slide before every question", offered when
  /// the quiz has category slides (not on a Jeopardy board, whose columns
  /// are the categories).
  Widget? _categorySlidesSwitch(BuildContext context, GameState game) {
    final onChanged = onSetCategorySlides;
    if (onChanged == null ||
        game.jeopardy != null ||
        game.isFinished ||
        !game.slides.any((slide) => slide.category != null)) {
      return null;
    }
    final missing = [
      for (final question in game.questionBank)
        if (game.categorySlideFor(question) == null) question,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          key: const ValueKey('category-slides-switch'),
          contentPadding: EdgeInsets.zero,
          dense: true,
          value: game.categorySlides,
          onChanged: onChanged,
          secondary: const Icon(Icons.slideshow_outlined),
          title: Text(context.tr('Kategorie-Folie vor jeder Frage zeigen')),
          subtitle: Text(
            context.tr(
              game.poker != null
                  ? 'Vor jeder Frage erscheint die Folie ihrer Kategorie; die Teams setzen, bevor die Frage aufgedeckt wird.'
                  : 'Vor jeder Frage erscheint die Folie ihrer Kategorie; erneut starten zeigt die Frage.',
            ),
          ),
        ),
        if (missing.isNotEmpty)
          CategorySlidesWarning(
            missing: missing.length,
            total: game.questionBank.length,
          ),
      ],
    );
  }

  /// Current engine state.
  final QuizEngineState state;

  /// Accepts or rejects the spoken answer of the active player.
  final ValueChanged<bool> onJudge;

  /// Closes the round and books the points.
  final VoidCallback onReveal;

  /// Closes the grace window early.
  final VoidCallback onLock;

  /// Starts the next pending question.
  final VoidCallback onNext;

  /// Takes a revealed question off the stage and returns to the Jeopardy board.
  final VoidCallback onCloseRound;

  /// Finishes the game once every question is played.
  final VoidCallback? onFinish;

  /// Ends the game before every question is played; asks for a
  /// confirmation first.
  final VoidCallback? onFinishEarly;

  Future<void> _confirmEarlyFinish(BuildContext context, GameState game) async {
    final running =
        game.round.question != null &&
        game.round.status != RoundStatus.revealed;
    final open =
        (game.jeopardy?.board.questionIds ?? game.questionBank.map((q) => q.id))
            .where((id) => !game.completedQuestionIds.contains(id))
            .length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.tr('Quiz vorzeitig beenden?')),
        content: Text(
          [
            if (running)
              context.tr(
                'Die laufende Runde wird abgebrochen und nicht gewertet.',
              ),
            context.tr('{0} Fragen wurden noch nicht gespielt.', [open]),
            context.tr(
              'Spieler und TV sehen danach die Abschlussseite. Rückgängig geht das nur durch Zurücksetzen des Spiels.',
            ),
          ].join('\n\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.tr('Abbrechen')),
          ),
          FilledButton(
            key: const ValueKey('confirm-finish-early'),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.tr('Quiz beenden')),
          ),
        ],
      ),
    );
    if (confirmed == true) onFinishEarly?.call();
  }

  final VoidCallback? onReopenBuzzer;
  final VoidCallback? onReopenBuzzerForAll;
  final VoidCallback? onEndRound;
  final ValueChanged<JudgeBuzzerEvent>? onJudgeBuzzer;

  /// The host switch for answers given aloud.
  Widget? _verbalSwitch(BuildContext context, GameState game) {
    final onChanged = onSetVerbalAnswers;
    if (onChanged == null || game.snowflake != null || game.isFinished) {
      return null;
    }
    final round = game.round;
    final pending =
        round.question != null &&
        round.question is! BuzzerQuestion &&
        round.status != RoundStatus.revealed &&
        round.verbal != game.verbalAnswers;
    return SwitchListTile(
      key: const ValueKey('verbal-answers-switch'),
      contentPadding: EdgeInsets.zero,
      dense: true,
      value: game.verbalAnswers,
      onChanged: onChanged,
      secondary: const Icon(Icons.record_voice_over_outlined),
      title: Text(context.tr('Antworten mündlich')),
      subtitle: Text(
        pending
            ? context.tr('Gilt ab der nächsten Frage.')
            : context.tr(
                'Spieler sagen ihre Antwort laut, du bewertest jeden Teilnehmer, auch ohne getippte Antwort. Buzzerfragen bleiben unverändert.',
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final game = state.game;
    final round = game.round;
    final question = round.question;
    final jeopardy = game.jeopardy;

    return PanelCard(
      title: context.tr("Live round"),
      icon: Icons.sensors,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Chip(
            visualDensity: VisualDensity.compact,
            label: Text(
              context.tr(round.status.name),
              style: theme.textTheme.labelSmall,
            ),
          ),
          if (game.canFinishEarly && !game.canFinish && onFinishEarly != null)
            IconButton(
              key: const ValueKey('finish-quiz-early'),
              tooltip: context.tr('Quiz vorzeitig beenden'),
              icon: const Icon(Icons.outlined_flag),
              onPressed: () => _confirmEarlyFinish(context, game),
            ),
        ],
      ),
      child: question == null
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (jeopardy != null && game.canFinish && onFinish != null)
                  FilledButton.icon(
                    key: const ValueKey('finish-quiz'),
                    onPressed: onFinish,
                    icon: const Icon(Icons.emoji_events_outlined),
                    label: Text(context.tr('Quiz abschließen')),
                  )
                else if (jeopardy != null)
                  EmptyHint(
                    jeopardy.pendingDailyDoubleId != null
                        ? context.tr(
                            "Daily Double! Place the wager on the board panel.",
                          )
                        : context.tr(
                            "No question on stage. Pick a cell on the board.",
                          ),
                    icon: Icons.grid_view,
                  )
                else ...[
                  EmptyHint(
                    context.tr("No question on stage. Pick one from the bank."),
                    icon: Icons.play_circle_outline,
                  ),
                  const SizedBox(height: 8),
                  if (game.canFinish && onFinish != null)
                    FilledButton.icon(
                      key: const ValueKey('finish-quiz'),
                      onPressed: onFinish,
                      icon: const Icon(Icons.emoji_events_outlined),
                      label: Text(context.tr('Quiz abschließen')),
                    )
                  else
                    OutlinedButton.icon(
                      onPressed: game.isStarted ? onNext : null,
                      icon: const Icon(Icons.skip_next),
                      label: Text(context.tr("Start next pending question")),
                    ),
                ],
                const SizedBox(height: 8),
                AnswersCard(game: game),
                ?_verbalSwitch(context, game),
                ?_categorySlidesSwitch(context, game),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (jeopardy != null && jeopardy.hasActiveQuestion) ...[
                  _JeopardyRoundBanner(game: game, jeopardy: jeopardy),
                  const SizedBox(height: 10),
                ],
                QuizMarkdown(
                  question.prompt,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                _QuestionContent(question: question),
                // The host's choice is the TV's: after the reveal the
                // solution media, or again those of the question.
                if (offersRevealMediaToggle(question, round.status) &&
                    onShowRevealMedia != null) ...[
                  RevealMediaToggle(
                    questionSide: round.showsQuestionMedia,
                    onChanged: (value) => onShowRevealMedia!(
                      ShowRevealMediaEvent(questionMedia: value),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                if (visibleQuestionMedia(
                  question,
                  round.status,
                  questionSide: round.showsQuestionMedia,
                ).question)
                  QuestionMediaView(
                    media: question.stageMedia,
                    revealRound: round,
                    playback: MediaPlayback.onDevice(
                      game,
                      stopped: latestHintPlays(round),
                    ),
                    playbackRevision: game.tvMediaRevision,
                    commandRevision: game.tvMediaCommandRevision,
                    maxMediaHeight: hostMediaHeight(context),
                  ),
                const SizedBox(height: 6),
                // Note, solution and answers each get their own card so they
                // cannot be mistaken for one another during a game.
                if (question.adminNotes.trim().isNotEmpty)
                  HostNoteCard(note: question.adminNotes),
                HintsCard(
                  game: game,
                  onShow: onShowHint,
                  onTakeBack: onTakeBackHint,
                ),
                SolutionCard(question: question, game: game),
                if (visibleQuestionMedia(
                  question,
                  round.status,
                  questionSide: round.showsQuestionMedia,
                ).solution)
                  QuestionMediaView(
                    media: question.solutionMedia,
                    playback: MediaPlayback.onDevice(game),
                    playbackRevision: game.tvMediaRevision,
                    commandRevision: game.tvMediaCommandRevision,
                    maxMediaHeight: hostMediaHeight(context),
                  ),
                if (game.round.answerDeadlineMicros case final deadline?)
                  AnswerCountdownBanner(
                    deadlineMicros: deadline,
                    hostNowMicros: hostNowMicros ?? () => game.hostTimeMicros,
                    onSkip: onSkipCountdown,
                  ),
                AnswersCard(game: game),
                ?_verbalSwitch(context, game),
                ?_categorySlidesSwitch(context, game),
                const SizedBox(height: 12),
                _RoundActions(
                  state: state,
                  onJudge: onJudge,
                  onJudgeBuzzer: onJudgeBuzzer,
                  onReveal: onReveal,
                  onLock: onLock,
                  onNext: onNext,
                  onCloseRound: onCloseRound,
                  onFinish: onFinish,
                  onReopenBuzzer: onReopenBuzzer,
                  onReopenBuzzerForAll: onReopenBuzzerForAll,
                  onEndRound: onEndRound,
                ),
                if (state.notice case final notice?) ...[
                  const SizedBox(height: 10),
                  Text(
                    context.tr(notice),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.outline,
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}

/// Shows what is at stake in the board question on stage.
class _JeopardyRoundBanner extends StatelessWidget {
  const _JeopardyRoundBanner({required this.game, required this.jeopardy});

  final GameState game;
  final JeopardyState jeopardy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final questionId = game.round.question?.id;
    final category = questionId == null
        ? null
        : jeopardy.board.categoryNameOf(questionId);
    final picker = game.participantName(jeopardy.currentTeamId);

    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        if (category != null)
          Chip(
            visualDensity: VisualDensity.compact,
            label: Text(category, style: theme.textTheme.labelSmall),
          ),
        Chip(
          visualDensity: VisualDensity.compact,
          avatar: jeopardy.activeIsDailyDouble
              ? const Icon(Icons.star, size: 14)
              : null,
          label: Text(
            context.tr("{0} pts{1}", [
              jeopardy.activePoints,
              jeopardy.activeIsDailyDouble ? ' · Daily Double' : '',
            ]),
            style: theme.textTheme.labelSmall,
          ),
        ),
        if (picker != null)
          Chip(
            visualDensity: VisualDensity.compact,
            label: Text(
              game.round.buzzerOpenForAll
                  ? context.tr("Buzzer für alle freigegeben")
                  : jeopardy.isStealRound
                  ? context.tr("Steal round · other teams than {0}", [picker])
                  : context.tr("{0} answers first", [picker]),
              style: theme.textTheme.labelSmall,
            ),
          ),
      ],
    );
  }
}

class _RoundActions extends StatefulWidget {
  const _RoundActions({
    required this.state,
    required this.onJudge,
    required this.onReveal,
    required this.onLock,
    required this.onNext,
    required this.onCloseRound,
    this.onFinish,
    this.onReopenBuzzer,
    this.onReopenBuzzerForAll,
    this.onEndRound,
    this.onJudgeBuzzer,
  });

  final QuizEngineState state;
  final ValueChanged<bool> onJudge;
  final VoidCallback onReveal;
  final VoidCallback onLock;
  final VoidCallback onNext;
  final VoidCallback onCloseRound;
  final VoidCallback? onReopenBuzzer;
  final VoidCallback? onFinish;
  final VoidCallback? onReopenBuzzerForAll;
  final VoidCallback? onEndRound;
  final ValueChanged<JudgeBuzzerEvent>? onJudgeBuzzer;

  @override
  State<_RoundActions> createState() => _RoundActionsState();
}

class _RoundActionsState extends State<_RoundActions> {
  final _reason = TextEditingController();

  @override
  void didUpdateWidget(_RoundActions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state.game.round.activePlayerId !=
            widget.state.game.round.activePlayerId ||
        oldWidget.state.game.round.startedAtHostMicros !=
            widget.state.game.round.startedAtHostMicros) {
      _reason.clear();
    }
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final onReveal = widget.onReveal;
    final onLock = widget.onLock;
    final onNext = widget.onNext;
    final onCloseRound = widget.onCloseRound;
    final onFinish = widget.onFinish;
    final onReopenBuzzer = widget.onReopenBuzzer;
    final onReopenBuzzerForAll = widget.onReopenBuzzerForAll;
    final onEndRound = widget.onEndRound;
    final game = state.game;
    final round = game.round;
    void judge(bool correct) {
      final onJudgeBuzzer = widget.onJudgeBuzzer;
      if (onJudgeBuzzer == null) {
        widget.onJudge(correct);
      } else {
        onJudgeBuzzer(
          JudgeBuzzerEvent(
            wasCorrect: correct,
            reason: _reason.text.trim(),
            playerId: round.activePlayerId,
            questionId: round.question?.id,
            startedAtHostMicros: round.startedAtHostMicros,
            resolvedAttempts: round.resolvedAttempts,
          ),
        );
      }
      _reason.clear();
    }

    if (game.poker?.betting ?? false) {
      return Text(
        context.tr("Einsatzphase: Einsätze im Pokerchips-Panel schließen."),
      );
    }
    final activeName = game.activePlayer?.name;
    final jeopardy = game.jeopardy;
    final passesToOthers =
        jeopardy != null &&
        jeopardy.hasActiveQuestion &&
        !jeopardy.isStealRound &&
        jeopardy.canSteal &&
        game.teams.length > 1;

    final question = round.question;
    if (round.manualGrading && round.status != RoundStatus.revealed) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.tr(
              'Punkte und Chips werden erst nach deiner Bewertung und der Auflösung vergeben.',
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            key: const ValueKey('open-grading'),
            onPressed: round.status.acceptsInput
                ? onReveal
                : GradingHost.maybeOf(context)?.open,
            icon: const Icon(Icons.fact_check_outlined),
            label: Text(
              context.tr(
                round.status.acceptsInput
                    ? 'Antworten schließen & bewerten'
                    : 'Bewertung öffnen',
              ),
            ),
          ),
        ],
      );
    }
    final limitReached =
        question is BuzzerQuestion &&
        question.retryLimit != null &&
        round.resolvedAttempts >= question.retryLimit! + 1;
    final answeredCorrectly = round.buzzerAnswerCorrect;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (round.status == RoundStatus.locked &&
            round.activePlayerId != null &&
            widget.onJudgeBuzzer != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: TextField(
              controller: _reason,
              decoration: InputDecoration(
                labelText: context.tr('Grund (optional)'),
              ),
            ),
          ),
        if (round.status == RoundStatus.locked && round.activePlayerId == null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              question is! BuzzerQuestion
                  ? context.tr("Zeit abgelaufen. Antworten sind geschlossen.")
                  : answeredCorrectly
                  ? context.tr(
                      "Richtig beantwortet. Der Spielleiter beendet die Frage.",
                    )
                  : limitReached
                  ? context.tr(
                      "Empfohlene Wiederholungen erreicht. Vorschlag: Runde beenden. Du kannst trotzdem fortsetzen.",
                    )
                  : context.tr(
                      "Buzzer gesperrt. Der Spielleiter gibt die nächste Antwort frei oder beendet die Runde.",
                    ),
            ),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: switch (round.status) {
            RoundStatus.idle => [
              if (game.canFinish && onFinish != null)
                FilledButton.icon(
                  key: const ValueKey('finish-quiz'),
                  onPressed: onFinish,
                  icon: const Icon(Icons.emoji_events_outlined),
                  label: Text(context.tr('Quiz abschließen')),
                )
              else if (jeopardy == null)
                FilledButton.icon(
                  onPressed: game.isStarted ? onNext : null,
                  icon: const Icon(Icons.skip_next),
                  label: Text(context.tr("Next question")),
                ),
            ],
            RoundStatus.acceptingAnswers => [
              if (round.question is BuzzerQuestion && onReopenBuzzer != null)
                OutlinedButton.icon(
                  onPressed: onReopenBuzzer,
                  icon: const Icon(Icons.lock_open),
                  label: Text(context.tr("Buzzer erneut freigeben")),
                ),
              if (round.question is BuzzerQuestion &&
                  onReopenBuzzerForAll != null)
                OutlinedButton.icon(
                  onPressed: onReopenBuzzerForAll,
                  icon: const Icon(Icons.groups),
                  label: Text(context.tr("Buzzer für alle freigeben")),
                ),
              if (onEndRound != null)
                OutlinedButton.icon(
                  onPressed: onEndRound,
                  icon: const Icon(Icons.stop),
                  label: Text(context.tr("Runde beenden")),
                ),
              if (round.buzzerQueue.isNotEmpty)
                FilledButton.icon(
                  onPressed: onLock,
                  icon: const Icon(Icons.lock_clock),
                  label: Text(context.tr("Lock buzzer now")),
                ),
              OutlinedButton.icon(
                onPressed: onReveal,
                icon: Icon(
                  passesToOthers ? Icons.swap_horiz : Icons.visibility,
                ),
                label: Text(
                  passesToOthers
                      ? context.tr("Close & pass to other teams")
                      : game.revealMode == SolutionRevealMode.atEnd
                      ? context.tr('Frage abschließen')
                      : context.tr("Close & reveal"),
                ),
              ),
            ],
            RoundStatus.locked => [
              if (question is BuzzerQuestion &&
                  round.activePlayerId == null &&
                  onReopenBuzzer != null &&
                  !answeredCorrectly)
                FilledButton.icon(
                  onPressed: onReopenBuzzer,
                  icon: const Icon(Icons.lock_open),
                  label: Text(
                    limitReached
                        ? context.tr("Trotzdem Buzzer freigeben")
                        : context.tr("Buzzer freigeben: Abstauben"),
                  ),
                ),
              if (question is BuzzerQuestion &&
                  round.activePlayerId == null &&
                  onReopenBuzzerForAll != null &&
                  !answeredCorrectly)
                OutlinedButton.icon(
                  onPressed: onReopenBuzzerForAll,
                  icon: const Icon(Icons.groups),
                  label: Text(context.tr("Buzzer für alle freigeben")),
                ),
              // After the clock ran out the picking team missed: the others
              // may still steal. "End round" would skip that.
              if (passesToOthers &&
                  round.activePlayerId == null &&
                  !answeredCorrectly)
                FilledButton.icon(
                  key: const ValueKey('pass-to-other-teams'),
                  onPressed: onReveal,
                  icon: const Icon(Icons.swap_horiz),
                  label: Text(context.tr("Close & pass to other teams")),
                ),
              if (onEndRound != null)
                OutlinedButton.icon(
                  onPressed: onEndRound,
                  icon: const Icon(Icons.stop),
                  label: Text(context.tr("Runde beenden")),
                ),
              if (round.activePlayerId != null)
                FilledButton.icon(
                  onPressed: () => judge(true),
                  icon: const Icon(Icons.check),
                  label: Text(
                    context.tr("{0} is right", [
                      activeName ?? context.tr("Player"),
                    ]),
                  ),
                ),
              if (round.activePlayerId != null)
                OutlinedButton.icon(
                  onPressed: () => judge(false),
                  icon: const Icon(Icons.close),
                  label: Text(context.tr("Wrong")),
                ),
            ],
            RoundStatus.revealed => [
              if (game.canFinish && onFinish != null)
                FilledButton.icon(
                  key: const ValueKey('finish-quiz'),
                  onPressed: onFinish,
                  icon: const Icon(Icons.emoji_events_outlined),
                  label: Text(context.tr('Quiz abschließen')),
                )
              else if (jeopardy == null)
                FilledButton.icon(
                  onPressed: game.isStarted ? onNext : null,
                  icon: const Icon(Icons.skip_next),
                  label: Text(context.tr("Next question")),
                )
              else
                FilledButton.icon(
                  onPressed: onCloseRound,
                  icon: const Icon(Icons.grid_view),
                  label: Text(context.tr("Back to the board")),
                ),
            ],
          },
        ),
      ],
    );
  }
}

/// What the players see besides the prompt, without marking the solution.
class _QuestionContent extends StatelessWidget {
  const _QuestionContent({required this.question});

  final Question question;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Exhaustive over the sealed hierarchy: a new kind needs a host renderer.
    final List<String> lines = switch (question) {
      MultipleChoiceQuestion(:final options) => [
        for (final (index, option) in options.indexed)
          '${String.fromCharCode(0x41 + index)}  ${option.label}',
      ],
      // The order the players and the TV see (the solution is in its card).
      OrderingQuestion(:final displayItems) => [
        for (final item in displayItems) item.label,
      ],
      MatchingQuestion(:final displayLeftItems, :final displayRightItems) => [
        for (final (i, left) in displayLeftItems.indexed)
          '${left.label}  ·  ${i < displayRightItems.length ? displayRightItems[i].label : ''}',
      ],
      ShortAnswerQuestion() ||
      LocationQuestion() ||
      ImagePinQuestion() ||
      CreativeQuestion() ||
      EstimationQuestion() ||
      TrueFalseQuestion() ||
      BuzzerQuestion() => const [],
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.tr(question.kindLabel),
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.outline,
            ),
          ),
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(line, style: theme.textTheme.bodySmall),
            ),
        ],
      ),
    );
  }
}

/// Rolling log of the embedded server.
class ServerLogPanel extends StatelessWidget {
  /// Creates the log panel.
  const ServerLogPanel({required this.logs, super.key});

  /// Entries to render, newest last.
  final List<ServerLogEntry> logs;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final recent = logs.reversed.take(12).toList(growable: false);

    return PanelCard(
      title: context.tr("Server log"),
      icon: Icons.terminal,
      child: recent.isEmpty
          ? EmptyHint(context.tr("Nothing logged yet."))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final entry in recent)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Text(
                      entry.message,
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontFamily: 'monospace',
                        color: switch (entry.level) {
                          ServerLogLevel.error => theme.colorScheme.error,
                          ServerLogLevel.warning => theme.colorScheme.tertiary,
                          ServerLogLevel.info => theme.colorScheme.outline,
                        },
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}
