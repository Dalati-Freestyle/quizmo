/// Panels of the quizmaster dashboard.
library;

import '../common/duel_panel.dart';
import '../common/buzzer_hold.dart';
import '../common/player_avatar.dart';
import '../common/category_slides_warning.dart';
import '../common/answer_countdown.dart';
import '../common/hint_views.dart';
import '../common/reveal_media.dart';
import '../common/question_media_view.dart';

import 'package:material_ui/material_ui.dart';

import '../diagnostics/diagnostics_panel.dart';
import '../l10n/app_localizations.dart';
import '../room_code/room_code_actions.dart';
import '../room_code/room_code_card.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../backend/relay_host.dart' show MemeUploadState;
import '../../backend/server_contract.dart';
import '../../core/engine/quiz_engine_bloc.dart';
import '../../core/models/models.dart';
import '../../core/net/block_protocol.dart' show BlockRefusal;
import '../../core/sync/clock.dart';
import '../common/adaptive_layout.dart';
import '../common/jeopardy_board_view.dart';
import 'host_server_cubit.dart';
import '../settings/internet_host/host_place_picker.dart';
import '../settings/internet_host/internet_host_dialog.dart';
import 'round_info_cards.dart';
import 'grading_dialog.dart';
import 'board_answerers_field.dart';
import 'team_admin.dart';
import '../common/media_playback.dart';
import '../common/quiz_markdown.dart';
import '../common/circus.dart';
import '../common/quizmo_theme.dart';
import '../common/host_clock.dart';
import '../common/round_countdown.dart';

import 'dart:async';

/// Start/stop control and reachability information of the embedded server.
class ServerControlPanel extends StatelessWidget {
  /// Creates the server panel.
  const ServerControlPanel({
    required this.state,
    required this.onStart,
    required this.onStop,
    required this.connectedPlayers,
    this.onOpenTvPreview,
    this.tvRoomCode = false,
    this.onTvRoomCode,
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

  /// Whether the TV shows the room code of an encrypted room
  /// (`GameState.tvRoomCode`).
  final bool tvRoomCode;

  /// Shows the room code on the TV or hides it; `null` without a switch.
  final ValueChanged<bool>? onTvRoomCode;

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
      title: kIsWeb || endpoint?.publicUri != null
          ? context.tr("Internet hosting")
          : context.tr("Embedded server"),
      icon: Icons.dns_outlined,
      trailing: _StatusDot(
        status: state.status,
        reconnecting: state.reconnecting,
      ),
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
            // The place holds for the whole lobby (#229).
            if (!kIsWeb && state.status != HostServerStatus.running)
              HostPlacePicker(
                enabled: state.status != HostServerStatus.starting,
              ),
            // Starting is the call to action; stopping a running show is
            // deliberately quiet.
            if (state.status == HostServerStatus.running)
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(44),
                  foregroundColor: theme.colorScheme.onSurface,
                  side: BorderSide(color: theme.colorScheme.outlineVariant),
                ),
                onPressed: onStop,
                icon: const Icon(Icons.stop),
                label: Text(context.tr("Stop server")),
              )
            else
              FilledButton.icon(
                onPressed: onStart,
                icon: const Icon(Icons.play_arrow),
                label: Text(switch (state.status) {
                  HostServerStatus.running => context.tr("Stop server"),
                  HostServerStatus.starting => context.tr("Starting…"),
                  HostServerStatus.failed => context.tr("Retry"),
                  HostServerStatus.stopped => context.tr("Start server"),
                }),
              ),
            if (state.reconnecting) ...[
              const SizedBox(height: QuizmoSpace.md),
              Semantics(
                liveRegion: true,
                child: Text(
                  context.tr(
                    'Internetverbindung unterbrochen. Quizmo verbindet sich von selbst wieder mit demselben Raum. Link und QR-Code bleiben gültig, danach geht das Spiel weiter.',
                  ),
                  key: const ValueKey('server-reconnecting'),
                ),
              ),
            ],
            if (state.signInNeeded) ...[
              const SizedBox(height: QuizmoSpace.md),
              if (state.reconnecting)
                Text(
                  context.tr(
                    'Deine Anmeldung am Server ist abgelaufen. Melde dich neu an, dann geht das Spiel im selben Raum weiter.',
                  ),
                ),
              FilledButton.icon(
                key: const ValueKey('server-sign-in'),
                onPressed: () => unawaited(showInternetHostDialog(context)),
                icon: const Icon(Icons.login),
                label: Text(context.tr('Am Server anmelden')),
              ),
            ],
            const SizedBox(height: QuizmoSpace.md),
            if (endpoint != null) ...[
              // The address that admits the room is the ticket of the panel.
              _CopyableUri(
                label: endpoint.publicUri == null
                    ? 'LAN'
                    : context.tr("Invitation"),
                uri: endpoint.lanUri,
                ticket: true,
              ),
              const SizedBox(height: QuizmoSpace.sm),
              _CopyableUri(
                label: context.tr("This device"),
                uri: endpoint.loopbackUri,
              ),
              _CopyableUri(
                label: context.tr("TV screen"),
                uri: endpoint.lanTvUri,
              ),
              if (roomCodeOf(endpoint.publicUri) case final code?) ...[
                const SizedBox(height: QuizmoSpace.md),
                RoomCodeCard(code),
                const SizedBox(height: QuizmoSpace.sm),
                if (onTvRoomCode case final onChanged?)
                  SwitchListTile(
                    key: const ValueKey('tv-room-code-switch'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(context.tr('Raum-Code auf dem TV zeigen')),
                    subtitle: Text(
                      context.tr(
                        'Neben der Einladung, solange keine Frage läuft. Wer den TV sieht, auch in einem Stream oder auf einem Foto, kann dann beitreten und alles mitlesen. Gilt nur für diesen Raum.',
                      ),
                    ),
                    value: tvRoomCode,
                    onChanged: onChanged,
                  ),
                const SizedBox(height: QuizmoSpace.sm),
                OutlinedButton.icon(
                  key: const ValueKey('host-connect-tv'),
                  onPressed: () =>
                      unawaited(connectScreen(context, endpoint.publicUri!)),
                  icon: const Icon(Icons.tv),
                  label: Text(context.tr('TV verbinden')),
                ),
                const SizedBox(height: QuizmoSpace.md),
              ],
              if (state.memeUpload case final upload?) _MemeUploadHint(upload),
              InfoRow(label: context.tr("Port"), value: '${endpoint.port}'),
              InfoRow(
                label: context.tr("Joined players"),
                value: '$connectedPlayers',
              ),
              _AlternativeAddresses(endpoint: endpoint),
              const SizedBox(height: QuizmoSpace.md),
              if (endpoint.publicUri == null)
                _WebClientHint(
                  isServed: state.servesWebClient,
                  outdatedVersion: state.outdatedWebClientVersion,
                ),
              const SizedBox(height: QuizmoSpace.sm),
              if (endpoint.publicUri == null)
                _TvScreenHint(isServed: state.servesWebClient),
              if (endpoint.publicUri != null)
                Text(
                  context.tr(
                    kIsWeb
                        ? "Share the invitation or TV link. Keep this tab open and this device awake while hosting."
                        : 'Teile den Einladungs- oder TV-Link. Lass Quizmo offen und dieses Gerät an, solange ihr spielt.',
                  ),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              if (onOpenTvPreview != null) ...[
                const SizedBox(height: QuizmoSpace.md),
                OutlinedButton.icon(
                  onPressed: onOpenTvPreview,
                  icon: const Icon(Icons.tv),
                  label: Text(context.tr("Open TV screen preview")),
                ),
              ],
            ] else
              InfoRow(label: context.tr("Port"), value: '${state.port}'),
            if (state.error case final error?) ...[
              const SizedBox(height: QuizmoSpace.sm),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.error_outline,
                    size: 18,
                    color: theme.colorScheme.error,
                  ),
                  const SizedBox(width: QuizmoSpace.sm),
                  Expanded(
                    child: Text(
                      context.tr(error),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }
}

/// How far the meme pictures of an encrypted room are, and what the host
/// should know when the server does not take them (#228).
class _MemeUploadHint extends StatelessWidget {
  const _MemeUploadHint(this.upload);

  final MemeUploadState upload;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget line(IconData icon, Color color, String text) => Padding(
      padding: const EdgeInsets.only(bottom: QuizmoSpace.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: QuizmoSpace.sm),
          Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
        ],
      ),
    );
    final warning = QuizmoColors.of(context).warning;
    return Semantics(
      liveRegion: upload.stopped != null,
      child: Column(
        key: const ValueKey('host-meme-upload'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (upload.stopped case final reason?)
            line(Icons.warning_amber, warning, switch (reason) {
              BlockRefusal.serverFull => context.tr(
                'Der Server hat keinen Platz mehr für Meme-Bilder. Geräte ohne die Sets müssen sie jetzt importieren.',
              ),
              BlockRefusal.roomFull => context.tr(
                'Der Platz dieses Raums für Meme-Bilder ist voll. Geräte ohne die Sets müssen sie jetzt importieren.',
              ),
              BlockRefusal.tooLarge || BlockRefusal.unavailable => context.tr(
                'Der Server nimmt keine Meme-Bilder an. Geräte ohne die Sets müssen sie importieren.',
              ),
            })
          else if (upload.waiting > 0)
            line(
              Icons.cloud_upload_outlined,
              theme.colorScheme.onSurfaceVariant,
              context.tr(
                'Verschlüsselte Meme-Bilder werden hochgeladen, noch {0}.',
                ['${upload.waiting}'],
              ),
            )
          else
            line(
              Icons.cloud_done_outlined,
              theme.colorScheme.onSurfaceVariant,
              context.tr(
                'Alle benötigten Meme-Bilder sind verschlüsselt auf dem Server.',
              ),
            ),
          if (upload.skipped.isNotEmpty)
            line(
              Icons.warning_amber,
              warning,
              context.tr(
                'Zu groß für den Server oder nicht lesbar, nur auf Geräten mit den Sets zu sehen: {0}',
                [upload.skipped.join(', ')],
              ),
            ),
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
      padding: const EdgeInsets.only(top: QuizmoSpace.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.tr("If the LAN address times out, try:"),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: QuizmoSpace.xs),
          Wrap(
            spacing: QuizmoSpace.sm,
            runSpacing: QuizmoSpace.xs,
            children: [
              for (final address in alternatives)
                ActionChip(
                  avatar: const Icon(Icons.content_copy, size: 16),
                  label: Text(
                    '$address:${endpoint.port}',
                    style: const TextStyle(
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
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
    final colour = theme.colorScheme.onSurfaceVariant;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(isServed ? Icons.tv : Icons.tv_off, size: 16, color: colour),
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

/// How players get into the lobby, right where the host starts the quiz: the
/// server section may stand several screens further down on a phone.
class LobbyServerNotice extends StatelessWidget {
  /// Creates the notice.
  const LobbyServerNotice({
    required this.state,
    required this.onStart,
    super.key,
  });

  final HostServerState state;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    if (state.endpoint case final endpoint?
        when state.status == HostServerStatus.running) {
      return _CopyableUri(
        label: context.tr('Invitation'),
        uri: endpoint.lanUri,
        ticket: true,
      );
    }
    final starting = state.status == HostServerStatus.starting;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.tr('Noch kann niemand beitreten: Starte zuerst den Server.'),
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: QuizmoSpace.sm),
        OutlinedButton.icon(
          key: const ValueKey('lobby-start-server'),
          onPressed: starting ? null : onStart,
          icon: const Icon(Icons.wifi_tethering),
          label: Text(
            starting ? context.tr('Starting…') : context.tr('Start server'),
          ),
        ),
      ],
    );
  }
}

class _CopyableUri extends StatelessWidget {
  const _CopyableUri({
    required this.label,
    required this.uri,
    this.ticket = false,
  });

  final String label;
  final Uri uri;

  /// Draws the row as an admission ticket with the copy action in the stub.
  final bool ticket;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    Future<void> copy() async {
      await Clipboard.setData(ClipboardData(text: uri.toString()));
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.tr("Copied {0}", [uri]))),
        );
      }
    }

    // Label above, address below on its own line: a full URL fits a phone
    // and a narrow column, and the whole row copies on a tap.
    final address = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        Text(
          uri.toString(),
          overflow: TextOverflow.ellipsis,
          maxLines: ticket ? 2 : 1,
          style:
              (ticket
                      ? theme.textTheme.titleMedium
                      : theme.textTheme.bodyMedium)
                  ?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurface,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
        ),
      ],
    );
    if (ticket) {
      return Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(QuizmoRadius.md),
          onTap: copy,
          child: TicketCard(
            axis: Axis.horizontal,
            stubExtent: 56,
            color: scheme.surfaceContainerHigh,
            padding: const EdgeInsets.symmetric(
              horizontal: QuizmoSpace.md,
              vertical: QuizmoSpace.md,
            ),
            stub: Icon(Icons.content_copy, size: 20, color: scheme.primary),
            child: address,
          ),
        ),
      );
    }
    return InkWell(
      borderRadius: BorderRadius.circular(QuizmoRadius.sm),
      onTap: copy,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            vertical: QuizmoSpace.xs,
            horizontal: QuizmoSpace.xs,
          ),
          child: Row(
            children: [
              Expanded(child: address),
              const SizedBox(width: QuizmoSpace.sm),
              Icon(
                Icons.content_copy,
                size: 18,
                color: scheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusDot extends StatelessWidget {
  const _StatusDot({required this.status, this.reconnecting = false});

  final HostServerStatus status;
  final bool reconnecting;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = QuizmoColors.of(context);
    // Icon, text and colour: the state never depends on colour alone.
    final (icon, color, label) = switch (status) {
      HostServerStatus.running when reconnecting => (
        Icons.sync_problem,
        colors.warning,
        context.tr('verbindet neu'),
      ),
      HostServerStatus.running => (Icons.podcasts, colors.success, 'live'),
      HostServerStatus.starting => (
        Icons.hourglass_top,
        colors.warning,
        context.tr("starting"),
      ),
      HostServerStatus.failed => (
        Icons.error_outline,
        scheme.error,
        context.tr("failed"),
      ),
      HostServerStatus.stopped => (
        Icons.stop_circle_outlined,
        scheme.onSurfaceVariant,
        context.tr("stopped"),
      ),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: QuizmoSpace.xs),
        Text(
          label,
          style: Theme.of(context).textTheme.labelLarge
              ?.copyWith(color: color, fontWeight: FontWeight.w700),
        ),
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
    this.onSetAvatarPolicy,
    this.onRemoveAvatar,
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

  /// Own pictures of the players (#167): allow them, take one away.
  final ValueChanged<bool>? onSetAvatarPolicy;
  final ValueChanged<String>? onRemoveAvatar;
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
          // A Meme-Party has no teams.
          if (onSetTeamPolicy case final setPolicy? when game.meme == null) ...[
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
          if (onSetAvatarPolicy case final setPolicy?)
            SwitchListTile(
              key: const ValueKey('allow-avatars'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(context.tr("Spieler dürfen ein eigenes Bild zeigen")),
              value: game.allowAvatars,
              onChanged: setPolicy,
            ),
          if (teamAdmin case final admin?
              when game.meme == null || game.teams.isNotEmpty) ...[
            TeamAdminList(game: game, actions: admin),
            const Divider(),
          ],
          if (players.isEmpty)
            EmptyHint(
              context.tr(
                'Warte auf Spieler. Teile die Adresse oder den QR-Code aus „Server“.',
              ),
              icon: Icons.hourglass_empty,
            )
          else
            Column(
              children: [
                for (final player in players)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: QuizmoSpace.xs,
                    ),
                    child: Row(
                      children: [
                        // Icon and colour, so the state never depends on
                        // colour alone (#12); the text below repeats it.
                        Icon(
                          connectionsAvailable && player.isConnected
                              ? Icons.wifi
                              : Icons.wifi_off,
                          size: 18,
                          color: connectionsAvailable && player.isConnected
                              ? QuizmoColors.of(context).success
                              : theme.colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: QuizmoSpace.md),
                        PlayerAvatar(player.id, size: 36),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                player.name,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color:
                                      connectionsAvailable && player.isConnected
                                      ? theme.colorScheme.onSurface
                                      : theme.colorScheme.onSurfaceVariant,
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
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                              if (game.round.hasSubmitted(player.id))
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.check,
                                      size: 12,
                                      color: QuizmoColors.of(context).success,
                                    ),
                                    const SizedBox(width: QuizmoSpace.xs),
                                    Flexible(
                                      child: Text(
                                        context.tr("Answer received."),
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                              color: theme
                                                  .colorScheme
                                                  .onSurfaceVariant,
                                            ),
                                      ),
                                    ),
                                  ],
                                ),
                              if (player.clockUnsure && player.isConnected)
                                const _ClockUnsureNote(),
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
                                  color: theme.colorScheme.onSurfaceVariant,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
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
                            } else if (action == 'avatar') {
                              onRemoveAvatar?.call(player.id);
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
                            if (onRemoveAvatar != null &&
                                player.avatarId != null)
                              PopupMenuItem(
                                value: 'avatar',
                                child: Text(context.tr('Bild entfernen')),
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

/// That the buzzer opens in a moment, and whose device was not ready (#231).
class _ReleaseNote extends StatelessWidget {
  const _ReleaseNote({required this.game, required this.style});

  final GameState game;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => BuzzerHoldBuilder(
    round: game.round,
    builder: (context, held) {
      final missing = [
        for (final id in game.round.release?.missingPlayerIds ?? const {})
          ?game.players[id]?.name,
      ];
      if (!held && missing.isEmpty) return const SizedBox.shrink();
      return Padding(
        key: const ValueKey('buzzer-release'),
        padding: const EdgeInsets.only(bottom: QuizmoSpace.sm),
        child: Text(
          [
            if (held) context.tr("Gleich geht's los"),
            if (missing.isNotEmpty)
              context.tr('Nicht bereit gemeldet: {0}', [missing.join(', ')]),
          ].join('\n'),
          style: style,
        ),
      );
    },
  );
}

/// Tells the host that presses of a device may be slightly off (#232).
class _ClockUnsureNote extends StatelessWidget {
  const _ClockUnsureNote();

  @override
  Widget build(BuildContext context) {
    final color = QuizmoColors.of(context).warning;
    return Tooltip(
      message: context.tr(
        'Die Verbindung dieses Geräts schwankt stark. Sein Buzzern kann um einige Millisekunden falsch gemessen werden. Näher am Router wird es besser.',
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.timer_off_outlined, size: 12, color: color),
          const SizedBox(width: QuizmoSpace.xs),
          Flexible(
            child: Text(
              context.tr('Uhrenabgleich unsicher'),
              style: Theme.of(context).textTheme.labelSmall,
            ),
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
                      color: paintedTeamColor(context, team.colorValue),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: QuizmoSpace.sm),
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
              _QuestionBankRow(
                game: game,
                question: question,
                onStart: canStart ? () => onStart(question.id) : null,
              ),
        ],
      ),
    );
  }
}

/// One question of the bank: kind, prompt, scoring and its start button.
///
/// The question on stage is marked (icon, weight and a tint), played ones
/// are struck through with a check, so the host sees where the quiz stands.
class _QuestionBankRow extends StatelessWidget {
  const _QuestionBankRow({
    required this.game,
    required this.question,
    required this.onStart,
  });

  final GameState game;
  final Question question;
  final VoidCallback? onStart;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final done = game.completedQuestionIds.contains(question.id);
    final onStage = !done && game.round.question?.id == question.id;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 2),
      padding: const EdgeInsets.symmetric(
        horizontal: QuizmoSpace.sm,
        vertical: QuizmoSpace.xs,
      ),
      decoration: BoxDecoration(
        color: onStage ? scheme.secondaryContainer : null,
        // Gold outline: the tint alone is too quiet on the warm surfaces.
        border: Border.all(
          color: onStage ? scheme.primary : Colors.transparent,
          width: 1.5,
        ),
        borderRadius: BorderRadius.circular(QuizmoRadius.sm),
      ),
      child: Row(
        children: [
          Icon(
            done
                ? Icons.check
                : switch (question) {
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
            size: 18,
            color: onStage
                ? scheme.onSecondaryContainer
                : scheme.onSurfaceVariant,
          ),
          const SizedBox(width: QuizmoSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  markdownToPlain(question.prompt),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: onStage ? FontWeight.w700 : FontWeight.w400,
                    color: onStage
                        ? scheme.onSecondaryContainer
                        : done
                        ? scheme.onSurfaceVariant
                        : scheme.onSurface,
                    decoration: done ? TextDecoration.lineThrough : null,
                  ),
                ),
                Text(
                  game.poker == null
                      ? '${context.tr(question.kindLabel)} · ${context.tr(question.scoringRule.label)}'
                      : context.tr("{0} · Teameinsatz in Chips", [
                          context.tr(question.kindLabel),
                        ]),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: onStage
                        ? scheme.onSecondaryContainer
                        : scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: QuizmoSpace.sm),
          TextButton(onPressed: onStart, child: Text(context.tr("Start"))),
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
    // After the end guests see the final standings, never a slide.
    final running =
        game.isFinished ||
        game.round.question != null &&
            game.round.status != RoundStatus.revealed;
    final scheme = theme.colorScheme;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 2),
      padding: const EdgeInsets.symmetric(
        horizontal: QuizmoSpace.sm,
        vertical: QuizmoSpace.xs,
      ),
      decoration: BoxDecoration(
        color: active ? scheme.secondaryContainer : null,
        borderRadius: BorderRadius.circular(QuizmoRadius.sm),
      ),
      child: Row(
        children: [
          Icon(
            Icons.slideshow_outlined,
            size: 18,
            color: active
                ? scheme.onSecondaryContainer
                : scheme.onSurfaceVariant,
          ),
          const SizedBox(width: QuizmoSpace.md),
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
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: active ? FontWeight.w700 : FontWeight.w400,
                    color: active ? scheme.onSecondaryContainer : null,
                  ),
                ),
                Text(
                  active
                      ? context.tr("Zwischenfolie · wird gezeigt")
                      : game.shownSlideIds.contains(slide.id)
                      ? context.tr("Zwischenfolie · schon gezeigt")
                      : context.tr("Zwischenfolie"),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: active
                        ? scheme.onSecondaryContainer
                        : scheme.onSurfaceVariant,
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
    required this.onSetAnswerers,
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

  /// Changes who may answer from the next question on.
  final ValueChanged<BoardAnswerers> onSetAnswerers;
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
          if (!game.isFinished) ...[
            BoardAnswerersField(
              value: jeopardy.answerers,
              onChanged: onSetAnswerers,
            ),
            const SizedBox(height: 4),
            Text(
              context.tr(
                "Gilt ab der nächsten Frage, nur in diesem Spiel. Beim Daily Double antwortet nur das Team am Zug.",
              ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
          ],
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
          // Before the start there is no question that has to end first.
          if (game.isStarted) ...[
            const SizedBox(height: 8),
            Text(
              game.isFinished
                  ? context.tr("Das Quiz ist schon beendet.")
                  : canPick
                  ? context.tr(
                      "Das Team am Zug kann selbst ein Feld auswählen. Stars mark Daily Doubles — only you can see them.",
                    )
                  : context.tr(
                      "Finish the current question to pick the next cell.",
                    ),
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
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
      margin: const EdgeInsets.only(bottom: QuizmoSpace.md),
      padding: const EdgeInsets.all(QuizmoSpace.md),
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(QuizmoRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                Icons.star,
                size: 18,
                color: theme.colorScheme.onPrimaryContainer,
              ),
              const SizedBox(width: QuizmoSpace.sm),
              Expanded(
                child: Text(
                  context.tr("Daily Double! {0} places a wager.", [
                    widget.teamName ?? context.tr('The picking team'),
                  ]),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: theme.colorScheme.onPrimaryContainer,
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
                style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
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
    this.stakesAction,
    super.key,
  });

  /// The next step while the teams of a Pokerchips quiz place their stakes.
  final Widget? stakesAction;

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
    final scheme = theme.colorScheme;
    final game = state.game;
    final round = game.round;
    final question = round.question;
    final jeopardy = game.jeopardy;

    // One line for "where are we": phase on the left, the answer clock and
    // the (rare, quiet) early end on the right. Inside a section frame the
    // line is part of the body; a panel with its own title row carries the
    // phase there and only adds the line when there is a clock or the flag.
    final framed = InSectionFrame.of(context);
    final pill = _RoundStatusPill(
      status: round.status,
      betting: game.poker?.betting ?? false,
    );
    final offersEarlyEnd =
        game.canFinishEarly && !game.canFinish && onFinishEarly != null;
    final hasClock =
        remainingAnswerTime(
          game,
          (hostNowMicros ?? () => game.hostTimeMicros)(),
        ) !=
        null;
    final Widget? header = !framed && !hasClock && !offersEarlyEnd
        ? null
        : Row(
            children: [
              Expanded(
                child: framed
                    ? Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: pill,
                      )
                    : const SizedBox.shrink(),
              ),
              const SizedBox(width: QuizmoSpace.sm),
              _HostRoundClock(game: game, hostNowMicros: hostNowMicros),
              if (offersEarlyEnd)
                IconButton(
                  key: const ValueKey('finish-quiz-early'),
                  tooltip: context.tr('Quiz vorzeitig beenden'),
                  color: scheme.onSurfaceVariant,
                  icon: const Icon(Icons.outlined_flag),
                  onPressed: () => _confirmEarlyFinish(context, game),
                ),
            ],
          );
    final settings = [
      ?_verbalSwitch(context, game),
      ?_categorySlidesSwitch(context, game),
    ];

    return PanelCard(
      title: context.tr("Live round"),
      icon: Icons.sensors,
      trailing: framed ? null : pill,
      child: question == null
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (header != null) ...[
                  header,
                  const SizedBox(height: QuizmoSpace.sm),
                ],
                if (jeopardy != null && game.canFinish && onFinish != null)
                  _primaryAction(
                    key: const ValueKey('finish-quiz'),
                    onPressed: onFinish,
                    icon: Icons.emoji_events_outlined,
                    label: context.tr('Quiz abschließen'),
                  )
                else if (jeopardy != null)
                  EmptyHint(
                    game.isFinished
                        ? context.tr("Das Quiz ist schon beendet.")
                        : jeopardy.pendingDailyDoubleId != null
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
                    game.isFinished
                        ? context.tr("Das Quiz ist schon beendet.")
                        : context.tr(
                            "No question on stage. Pick one from the bank.",
                          ),
                    icon: Icons.play_circle_outline,
                  ),
                  const SizedBox(height: QuizmoSpace.xs),
                  if (game.canFinish && onFinish != null)
                    _primaryAction(
                      key: const ValueKey('finish-quiz'),
                      onPressed: onFinish,
                      icon: Icons.emoji_events_outlined,
                      label: context.tr('Quiz abschließen'),
                    )
                  else if (!game.isFinished)
                    _primaryAction(
                      onPressed: game.isStarted ? onNext : null,
                      icon: Icons.skip_next,
                      label: context.tr("Start next pending question"),
                    ),
                ],
                const SizedBox(height: QuizmoSpace.md),
                AnswersCard(game: game),
                if (settings.isNotEmpty) ...[
                  const SizedBox(height: QuizmoSpace.sm),
                  const Divider(),
                  ...settings,
                ],
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (header != null) ...[
                  header,
                  const SizedBox(height: QuizmoSpace.sm),
                  if (hasClock)
                    _HostRoundClock(
                      game: game,
                      hostNowMicros: hostNowMicros,
                      fuse: true,
                    )
                  else
                    const SizedBox(height: QuizmoSpace.xs),
                ],
                if (jeopardy != null && jeopardy.hasActiveQuestion) ...[
                  _JeopardyRoundBanner(game: game, jeopardy: jeopardy),
                  const SizedBox(height: QuizmoSpace.sm),
                ],
                // The question is the one large thing of the panel.
                QuizMarkdown(
                  question.prompt,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: QuizmoSpace.xs),
                _QuestionContent(question: question),
                if (game.round.answerDeadlineMicros case final deadline?)
                  AnswerCountdownBanner(
                    deadlineMicros: deadline,
                    hostNowMicros: hostNowMicros ?? () => game.hostTimeMicros,
                    onSkip: onSkipCountdown,
                  ),
                // The next step sits right below the question, where it does
                // not move while answers come in.
                const SizedBox(height: QuizmoSpace.sm),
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
                  stakesAction: stakesAction,
                ),
                if (state.notice case final notice?) ...[
                  const SizedBox(height: QuizmoSpace.sm),
                  Text(
                    context.tr(notice),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
                const SizedBox(height: QuizmoSpace.sm),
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
                  const SizedBox(height: QuizmoSpace.sm),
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
                // Answers, solution, hints and note each get their own card so
                // they cannot be mistaken for one another during a game. A
                // spoken answer is judged against the solution, so a buzzer
                // round shows it first.
                if (question is! BuzzerQuestion) AnswersCard(game: game),
                if (question is BuzzerQuestion &&
                    !visibleQuestionMedia(
                      question,
                      round.status,
                      questionSide: round.showsQuestionMedia,
                    ).solution)
                  // What was said next to what is right: side by side where
                  // the panel is wide enough.
                  LayoutBuilder(
                    builder: (context, constraints) =>
                        constraints.maxWidth >= 640
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: SolutionCard(
                                  question: question,
                                  game: game,
                                ),
                              ),
                              const SizedBox(width: QuizmoSpace.sm),
                              Expanded(child: AnswersCard(game: game)),
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              SolutionCard(question: question, game: game),
                              AnswersCard(game: game),
                            ],
                          ),
                  )
                else ...[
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
                  if (question is BuzzerQuestion) AnswersCard(game: game),
                ],
                HintsCard(
                  game: game,
                  onShow: onShowHint,
                  onTakeBack: onTakeBackHint,
                ),
                if (question.adminNotes.trim().isNotEmpty)
                  HostNoteCard(note: question.adminNotes),
                if (settings.isNotEmpty) ...[
                  const SizedBox(height: QuizmoSpace.sm),
                  const Divider(),
                  ...settings,
                ],
              ],
            ),
    );
  }
}

/// The one obvious next step of the round: full width, tall, filled. Every
/// other control of the live round is outlined, tonal or text.
Widget _primaryAction({
  required VoidCallback? onPressed,
  required IconData icon,
  required String label,
  Key? key,
}) => FilledButton.icon(
  key: key,
  style: FilledButton.styleFrom(
    minimumSize: const Size.fromHeight(52),
    textStyle: const TextStyle(
      fontFamily: QuizmoFonts.body,
      fontSize: 16,
      fontWeight: FontWeight.w700,
    ),
  ),
  onPressed: onPressed,
  icon: Icon(icon),
  label: Text(label, textAlign: TextAlign.center),
);

/// Phase of the round as icon and text on a tinted pill.
class _RoundStatusPill extends StatelessWidget {
  const _RoundStatusPill({required this.status, this.betting = false});

  final RoundStatus status;

  /// Pokerchips: the teams still place their stakes.
  final bool betting;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = QuizmoColors.of(context);
    final (icon, background, foreground) = switch (status) {
      RoundStatus.idle => (
        Icons.pause_circle_outline,
        scheme.surfaceContainerHighest,
        scheme.onSurfaceVariant,
      ),
      RoundStatus.acceptingAnswers => (
        Icons.sensors,
        scheme.primaryContainer,
        scheme.onPrimaryContainer,
      ),
      RoundStatus.locked => (
        Icons.lock_outline,
        colors.warningContainer,
        colors.onWarningContainer,
      ),
      RoundStatus.revealed => (
        Icons.visibility_outlined,
        colors.successContainer,
        colors.onSuccessContainer,
      ),
    };
    return AnimatedContainer(
      duration: QuizmoMotion.of(context, QuizmoMotion.base),
      curve: QuizmoMotion.move,
      padding: const EdgeInsets.symmetric(
        horizontal: QuizmoSpace.md,
        vertical: QuizmoSpace.xs + 2,
      ),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(QuizmoRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: foreground),
          const SizedBox(width: QuizmoSpace.xs + 2),
          Flexible(
            child: Text(
              context.tr(betting ? 'Einsatzphase' : status.name),
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelLarge
                  ?.copyWith(color: foreground, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

/// The running answer clock of the host: large tabular seconds in marquee
/// gold, the red accent for the last five. With [fuse] the same clock as a
/// burning fuse (decoration; the number is its text). Nothing while no clock
/// runs.
class _HostRoundClock extends StatefulWidget {
  const _HostRoundClock({
    required this.game,
    this.hostNowMicros,
    this.fuse = false,
  });

  final GameState game;
  final bool fuse;
  final int Function()? hostNowMicros;

  @override
  State<_HostRoundClock> createState() => _HostRoundClockState();
}

class _HostRoundClockState extends State<_HostRoundClock> {
  Timer? _ticker;
  int? _shown;

  int _now() =>
      widget.hostNowMicros?.call() ??
      HostClock.maybeOf(context)?.call() ??
      widget.game.hostTimeMicros;

  int? _seconds() {
    final remaining = remainingAnswerTime(widget.game, _now());
    return remaining == null ? null : (remaining.inMilliseconds / 1000).ceil();
  }

  @override
  void initState() {
    super.initState();
    // Repaints only when the shown second changes.
    _ticker = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (mounted && _seconds() != _shown) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final seconds = _shown = _seconds();
    if (seconds == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final urgent = seconds <= 5;
    if (widget.fuse) {
      final limit = widget.game.round.question?.timeLimit.inSeconds ?? 0;
      return Padding(
        padding: const EdgeInsets.only(bottom: QuizmoSpace.sm),
        child: FuseBar(
          remaining: limit <= 0 ? 0 : seconds / limit,
          urgent: urgent,
          height: 6,
        ),
      );
    }
    final color = urgent ? scheme.tertiary : scheme.primary;
    final expired = seconds == 0;
    final label = expired ? context.tr("Time's up") : '$seconds s';
    return Semantics(
      liveRegion: urgent,
      label: context.tr('Verbleibende Zeit: {0}', [label]),
      child: ExcludeSemantics(
        child: Row(
          key: const ValueKey('host-round-clock'),
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              urgent ? Icons.timer : Icons.timer_outlined,
              size: 20,
              color: color,
            ),
            const SizedBox(width: QuizmoSpace.xs),
            Text(
              label,
              style: theme.textTheme.headlineSmall?.copyWith(
                color: color,
                fontSize: expired ? 18 : null,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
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
      spacing: QuizmoSpace.sm,
      runSpacing: QuizmoSpace.xs,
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
        // After the reveal the turn has moved on to the next team.
        if (picker != null && game.round.status != RoundStatus.revealed)
          Chip(
            visualDensity: VisualDensity.compact,
            label: Text(
              game.round.buzzerOpenForAll
                  ? context.tr(
                      game.round.question is BuzzerQuestion
                          ? "Alle dürfen buzzern"
                          : "Alle dürfen antworten",
                    )
                  : jeopardy.isStealRound
                  ? context.tr("Steal round · other teams than {0}", [picker])
                  : jeopardy.canSteal
                  ? context.tr("{0} answers first", [picker])
                  : context.tr("{0} answers", [picker]),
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
    this.stakesAction,
  });

  final Widget? stakesAction;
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

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    if (game.poker?.betting ?? false) {
      return widget.stakesAction ?? const SizedBox.shrink();
    }
    final activeName = game.activePlayer?.name;
    final jeopardy = game.jeopardy;
    final passesToOthers =
        jeopardy != null &&
        jeopardy.hasActiveQuestion &&
        !jeopardy.isStealRound &&
        !round.buzzerOpenForAll &&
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
            style: muted,
          ),
          const SizedBox(height: QuizmoSpace.md),
          _primaryAction(
            key: const ValueKey('open-grading'),
            onPressed: round.status.acceptsInput
                ? onReveal
                : GradingHost.maybeOf(context)?.open,
            icon: Icons.fact_check_outlined,
            label: context.tr(
              round.status.acceptsInput
                  ? 'Antworten schließen & bewerten'
                  : 'Bewertung öffnen',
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
    final isBuzzer = question is BuzzerQuestion;
    final judging =
        round.status == RoundStatus.locked && round.activePlayerId != null;

    // Every step the phase offers, the recommended one first. The first one
    // becomes the single filled button, the others stay outlined below it.
    final steps = <_RoundStep>[
      ...switch (round.status) {
        RoundStatus.idle => [
          if (game.canFinish && onFinish != null)
            _RoundStep(
              key: const ValueKey('finish-quiz'),
              onPressed: onFinish,
              icon: Icons.emoji_events_outlined,
              label: context.tr('Quiz abschließen'),
            )
          else if (jeopardy == null && !game.isFinished)
            _RoundStep(
              onPressed: game.isStarted ? onNext : null,
              icon: Icons.skip_next,
              label: context.tr("Next question"),
            ),
        ],
        RoundStatus.acceptingAnswers => [
          // Somebody buzzed: hand over the floor. Otherwise: close.
          if (round.buzzerQueue.isNotEmpty)
            _RoundStep(
              onPressed: onLock,
              icon: Icons.lock_clock,
              label: context.tr("Lock buzzer now"),
            ),
          _RoundStep(
            onPressed: onReveal,
            icon: passesToOthers ? Icons.swap_horiz : Icons.visibility,
            label: passesToOthers
                ? context.tr("Close & pass to other teams")
                : game.revealMode == SolutionRevealMode.atEnd
                ? context.tr('Frage abschließen')
                : context.tr("Close & reveal"),
          ),
          if (isBuzzer && onReopenBuzzer != null)
            _RoundStep(
              onPressed: onReopenBuzzer,
              icon: Icons.lock_open,
              label: context.tr("Buzzer erneut freigeben"),
            ),
          if (isBuzzer && onReopenBuzzerForAll != null)
            _RoundStep(
              onPressed: onReopenBuzzerForAll,
              icon: Icons.groups,
              label: context.tr("Buzzer für alle freigeben"),
            ),
          if (onEndRound != null)
            _RoundStep(
              onPressed: onEndRound,
              icon: Icons.stop,
              label: context.tr("Runde beenden"),
            ),
        ],
        // The vote of a creative task (#101) runs while the answers are
        // closed; only revealing ends it.
        RoundStatus.locked when round.voting => [
          _RoundStep(
            key: const ValueKey('end-vote'),
            onPressed: onReveal,
            icon: Icons.how_to_vote_outlined,
            label: context.tr('Abstimmung beenden & auflösen'),
          ),
        ],
        RoundStatus.locked when round.duel?.isRunning ?? false => [
          if (onEndRound != null)
            _RoundStep(
              onPressed: onEndRound,
              icon: Icons.stop,
              label: context.tr("Runde beenden"),
            ),
        ],
        RoundStatus.locked => [
          // After the clock ran out the picking team missed: the others
          // may still steal. "End round" would skip that.
          if (passesToOthers && !judging && !answeredCorrectly)
            _RoundStep(
              key: const ValueKey('pass-to-other-teams'),
              onPressed: onReveal,
              icon: Icons.swap_horiz,
              label: context.tr("Close & pass to other teams"),
            ),
          // Past the recommended retries (or without anything to reopen)
          // ending the round is the suggestion.
          if (onEndRound != null &&
              !judging &&
              (limitReached || answeredCorrectly || !isBuzzer))
            _RoundStep(
              onPressed: onEndRound,
              icon: Icons.stop,
              label: context.tr("Runde beenden"),
            ),
          if (isBuzzer &&
              !judging &&
              onReopenBuzzer != null &&
              !answeredCorrectly)
            _RoundStep(
              onPressed: onReopenBuzzer,
              icon: Icons.lock_open,
              label: limitReached
                  ? context.tr("Trotzdem Buzzer freigeben")
                  : context.tr("Buzzer freigeben: Abstauben"),
            ),
          if (isBuzzer &&
              !judging &&
              onReopenBuzzerForAll != null &&
              !answeredCorrectly)
            _RoundStep(
              onPressed: onReopenBuzzerForAll,
              icon: Icons.groups,
              label: context.tr("Buzzer für alle freigeben"),
            ),
          if (onEndRound != null &&
              (judging || !(limitReached || answeredCorrectly || !isBuzzer)))
            _RoundStep(
              onPressed: onEndRound,
              icon: Icons.stop,
              label: context.tr("Runde beenden"),
            ),
        ],
        RoundStatus.revealed => [
          if (game.canFinish && onFinish != null)
            _RoundStep(
              key: const ValueKey('finish-quiz'),
              onPressed: onFinish,
              icon: Icons.emoji_events_outlined,
              label: context.tr('Quiz abschließen'),
            )
          else if (jeopardy == null && !game.isFinished)
            _RoundStep(
              onPressed: game.isStarted ? onNext : null,
              icon: Icons.skip_next,
              label: context.tr("Next question"),
            )
          else if (jeopardy != null)
            _RoundStep(
              onPressed: onCloseRound,
              icon: Icons.grid_view,
              label: context.tr("Back to the board"),
            ),
        ],
      },
    ];
    // While a spoken answer is judged, the verdict is the next step and
    // everything else is secondary.
    final primary = judging || steps.isEmpty ? null : steps.first;
    final secondary = judging ? steps : steps.skip(1).toList();
    final colors = QuizmoColors.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (round.release != null && round.status.acceptsInput)
          _ReleaseNote(game: game, style: muted),
        if (round.status == RoundStatus.locked && round.duel != null)
          Padding(
            padding: const EdgeInsets.only(bottom: QuizmoSpace.sm),
            child: DuelPanel(game: game),
          )
        else if (round.status == RoundStatus.locked &&
            round.activePlayerId == null)
          Padding(
            padding: const EdgeInsets.only(bottom: QuizmoSpace.sm),
            child: Text(
              round.checkingLate
                  ? context.tr(
                      'Zeit abgelaufen, letzte Antworten werden geprüft',
                    )
                  : question is! BuzzerQuestion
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
              style: muted,
            ),
          ),
        if (judging) ...[
          // Two large verdicts side by side: right is filled, wrong outlined,
          // each with its own icon.
          Row(
            children: [
              Expanded(
                flex: 3,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(56),
                    backgroundColor: colors.success,
                    foregroundColor: colors.onSuccess,
                  ),
                  onPressed: () => judge(true),
                  icon: const Icon(Icons.check),
                  label: Text(
                    context.tr("{0} is right", [
                      activeName ?? context.tr("Player"),
                    ]),
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
              const SizedBox(width: QuizmoSpace.sm),
              Expanded(
                flex: 2,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(56),
                    foregroundColor: scheme.error,
                    side: BorderSide(color: scheme.error),
                  ),
                  onPressed: () => judge(false),
                  icon: const Icon(Icons.close),
                  label: Text(context.tr("Wrong")),
                ),
              ),
            ],
          ),
          if (widget.onJudgeBuzzer != null)
            Padding(
              padding: const EdgeInsets.only(top: QuizmoSpace.sm),
              child: TextField(
                controller: _reason,
                decoration: InputDecoration(
                  labelText: context.tr('Grund (optional)'),
                ),
              ),
            ),
        ],
        if (primary != null)
          _primaryAction(
            key: primary.key,
            onPressed: primary.onPressed,
            icon: primary.icon,
            label: primary.label,
          ),
        if (secondary.isNotEmpty) ...[
          const SizedBox(height: QuizmoSpace.sm),
          Wrap(
            spacing: QuizmoSpace.sm,
            runSpacing: QuizmoSpace.sm,
            children: [
              for (final step in secondary)
                OutlinedButton.icon(
                  key: step.key,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 44),
                    foregroundColor: scheme.onSurface,
                    side: BorderSide(color: scheme.outlineVariant),
                  ),
                  onPressed: step.onPressed,
                  icon: Icon(step.icon, size: 18),
                  label: Text(step.label),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// One step the host may take in the current phase of the round.
class _RoundStep {
  const _RoundStep({
    required this.onPressed,
    required this.icon,
    required this.label,
    this.key,
  });

  final VoidCallback? onPressed;
  final IconData icon;
  final String label;
  final Key? key;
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
      padding: const EdgeInsets.only(bottom: QuizmoSpace.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.tr(question.kindLabel),
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.only(top: QuizmoSpace.xs),
              child: Text(line, style: theme.textTheme.bodyMedium),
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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (recent.isEmpty) EmptyHint(context.tr("Nothing logged yet.")),
          for (final entry in recent)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(
                entry.message,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: switch (entry.level) {
                    ServerLogLevel.error => theme.colorScheme.error,
                    ServerLogLevel.warning => QuizmoColors.of(context).warning,
                    ServerLogLevel.info => theme.colorScheme.onSurfaceVariant,
                  },
                ),
              ),
            ),
          const Divider(height: QuizmoSpace.xl),
          const DiagnosticsControls(),
        ],
      ),
    );
  }
}
