/// The player shell: join form and live game view in one route.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../common/buzzer_hold.dart';
import '../common/duel_panel.dart';
import '../common/game_sounds.dart';
import '../common/player_avatar.dart';
import '../common/warmup_view.dart';
import '../settings/avatar_settings.dart';
import '../diagnostics/diagnostics_notice.dart';
import '../l10n/app_localizations.dart';
import '../room_code/room_code_actions.dart';
import '../room_code/room_code_card.dart';
import '../discovery/lan_host_list.dart';
import '../settings/settings_page.dart';
import '../settings/stage_settings.dart';
import '../settings/vibration_settings.dart';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../core/models/models.dart';
import '../../core/net/quiz_client.dart';
import '../../core/net/room_keys.dart';
import '../../core/net/session_uri.dart';
import '../../core/sync/clock.dart';
import '../common/quiz_design_theme.dart';
import '../memes/meme_player_view.dart' deferred as meme_player;
import '../common/hint_views.dart';
import '../common/media_preload_view.dart';
import '../common/reveal_media.dart';
import '../common/info_slide_view.dart';
import '../common/joker_play_form.dart';
import 'poker_category_view.dart';
import 'player_reactions.dart';
import 'player_roster.dart';
import 'social_bar.dart';
import 'questions/creative_question_view.dart';
import '../common/creative_gallery.dart';
import '../common/joker_texts.dart';
import '../common/host_clock.dart';
import '../common/knockout_texts.dart';
import '../common/pin_picture.dart';
import '../common/adaptive_layout.dart';
import '../common/circus.dart';
import '../common/quizmo_logo.dart';
import '../common/quizmo_theme.dart';
import '../common/jeopardy_board_view.dart';
import '../common/scoreboard_view.dart';
import '../common/session_notifications.dart';
import '../common/slow_connection_hint.dart';
import '../common/stage_beside.dart';
import '../common/connection_status_view.dart';
import 'submission_status_view.dart';
import '../spectator/tv_page.dart';
import 'join_queue_notice.dart';
import 'round_overview.dart';
import 'player_final_page.dart';
import 'player_session_cubit.dart';
import 'player_stage.dart';
import 'team_join_view.dart';
import 'questions/buzzer_question_view.dart';
import 'questions/new_question_views.dart';
import 'your_turn.dart';
import 'answer_haptics.dart';
import '../common/question_media_view.dart';
import '../common/question_result_view.dart';
import '../common/revealed_solution.dart';
import '../common/snowflake_result_view.dart';
import '../common/quiz_review_view.dart';
import '../common/round_countdown.dart';
import 'questions/multiple_choice_question_view.dart';
import '../common/answer_countdown.dart';
import 'team_answer_card.dart';
import 'team_inputs_view.dart';
import '../common/media_playback.dart';
import '../common/quiz_markdown.dart';
import '../common/location_map.dart';

/// Player facing screen.
///
/// The join form and the game board share one route so that a reconnect does
/// not tear down the navigation stack.
class PlayerPage extends StatelessWidget {
  /// Creates the player screen, optionally pre-filled with [initialHostUri].
  const PlayerPage({
    this.initialHostUri,
    this.restoresSession = false,
    this.onHome,
    super.key,
  });

  /// Opens the main menu when this is the first page (an invitation link);
  /// otherwise the back arrow leads there.
  final VoidCallback? onHome;

  /// Host address to pre-fill, for example when joining the local host.
  final Uri? initialHostUri;

  /// Whether [initialHostUri] is only where this device played last, not a
  /// host somebody chose: a game found in the LAN may replace it.
  final bool restoresSession;

  @override
  Widget build(BuildContext context) {
    return BlocProvider<PlayerSessionCubit>(
      create: (_) => PlayerSessionCubit()..restore(host: initialHostUri),
      child: _PlayerView(
        initialHostUri: initialHostUri,
        restoresSession: restoresSession,
        onHome: onHome,
      ),
    );
  }
}

class _PlayerView extends StatefulWidget {
  const _PlayerView({
    required this.restoresSession,
    this.initialHostUri,
    this.onHome,
  });

  final Uri? initialHostUri;
  final bool restoresSession;
  final VoidCallback? onHome;

  @override
  State<_PlayerView> createState() => _PlayerViewState();
}

/// The measured clock of this device: rebuilds alone with every measurement.
class _MeasuredClock extends StatelessWidget {
  const _MeasuredClock({required this.builder});

  final Widget Function(BuildContext context, int offset, int roundTrip)
  builder;

  @override
  Widget build(BuildContext context) =>
      BlocSelector<PlayerSessionCubit, PlayerSessionState, (int, int)>(
        selector: (state) => (state.clockOffsetMicros, state.roundTripMicros),
        builder: (context, clock) => builder(context, clock.$1, clock.$2),
      );
}

class _PlayerViewState extends State<_PlayerView> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      context.read<PlayerSessionCubit>().resume();
    }
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<PlayerSessionCubit, PlayerSessionState>(
      listenWhen: (previous, current) =>
          current.isConnected &&
          current.error != null &&
          previous.error != current.error,
      listener: (context, state) =>
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(context.tr(state.error!)))),
      buildWhen: (previous, current) => !previous.onlyClockMoved(current),
      // The quiz design (#97) colours the whole page, app bar included.
      builder: (context, state) => QuizDesignTheme.of(
        state.game,
        followDevice: true,
        child: Builder(builder: (context) => _page(context, state)),
      ),
    );
  }

  /// Opens the main menu; somebody who plays is asked first.
  Future<void> _goHome(BuildContext context, PlayerSessionState state) async {
    final playing = state.playerId != null && !(state.game?.isOver ?? false);
    if (playing) {
      final leave = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(context.tr('Zum Hauptmenü?')),
          content: Text(
            context.tr(
              'Du verlässt das laufende Spiel. Über „Als Spieler beitreten“ oder den Link kommst du zurück.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.tr('Cancel')),
            ),
            FilledButton(
              key: const ValueKey('player-home-confirm'),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: () => Navigator.pop(context, true),
              child: Text(context.tr('Hauptmenü')),
            ),
          ],
        ),
      );
      if (leave != true) return;
    }
    if (mounted) widget.onHome?.call();
  }

  Widget _page(BuildContext context, PlayerSessionState state) => HostClock(
    nowMicros: context.read<PlayerSessionCubit>().hostNowMicros,
    child: BuzzerHoldBuilder(
      round: state.game?.round ?? const RoundState(),
      builder: (context, held) => _heldPage(context, state, held),
    ),
  );

  Widget _heldPage(BuildContext context, PlayerSessionState state, bool held) {
    final scheme = Theme.of(context).colorScheme;
    // Gold while the host waits for this device.
    final yourTurn = pendingTurn(state, held: held) != null;
    final marquee = QuizmoColors.of(context);
    // The stage light stands behind joining and waiting, never behind
    // a question.
    final lobby = _inLobby(state);
    final scaffold = Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        key: const ValueKey('player-app-bar'),
        backgroundColor: yourTurn
            ? marquee.marquee
            : lobby
            ? Colors.transparent
            : null,
        foregroundColor: yourTurn ? marquee.onMarquee : null,
        leading: widget.onHome == null || Navigator.of(context).canPop()
            ? null
            : IconButton(
                key: const ValueKey('player-home'),
                tooltip: context.tr('Hauptmenü'),
                icon: const Icon(Icons.home_outlined),
                onPressed: () => _goHome(context, state),
              ),
        // On a narrow phone with many actions only the logo stays.
        title: LayoutBuilder(
          builder: (context, constraints) {
            final logoSize = constraints.maxWidth.clamp(0.0, 32.0);
            // The quiz's own logo (#97) replaces the Quizmo logo.
            final design = state.game?.design;
            final logo = design != null && design.logo != null
                ? DesignLogo(
                    design: design,
                    height: logoSize,
                    baseUri: state.playerId == null
                        ? null
                        : context.read<PlayerSessionCubit>().mediaBaseUri,
                  )
                : QuizmoLogo(size: logoSize);
            // No room: rather no logo than a dot.
            if (logoSize < 20) return const SizedBox.shrink();
            if (constraints.maxWidth < 96) {
              return Align(alignment: Alignment.centerLeft, child: logo);
            }
            return Row(
              children: [
                logo,
                const SizedBox(width: QuizmoSpace.md),
                Flexible(
                  child: Text(
                    state.serverName ?? context.tr("Join a quiz"),
                    overflow: TextOverflow.ellipsis,
                    // The title style of the theme carries its own colour.
                    style: yourTurn
                        ? TextStyle(color: marquee.onMarquee)
                        : null,
                  ),
                ),
              ],
            );
          },
        ),
        actions: [
          const SettingsButton(hostSettings: false),
          if (state.game?.teams[state.me?.teamId] case final team?
              when state.isConnected && state.game!.allowTeamRename)
            IconButton(
              tooltip: context.tr("Team umbenennen: {0}", [team.name]),
              icon: const Icon(Icons.drive_file_rename_outline),
              onPressed: () async {
                final name = await showTeamNameDialog(context, team.name);
                if (name != null && context.mounted) {
                  context.read<PlayerSessionCubit>().renameTeam(name);
                }
              },
            ),
          if (state.isConnected && state.game?.resultsHidden != true)
            Padding(
              padding: const EdgeInsets.only(right: QuizmoSpace.md),
              child: Center(
                child: Chip(
                  visualDensity: VisualDensity.compact,
                  avatar: const Icon(Icons.star, size: 14),
                  labelStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                  label: Text(
                    '${state.myScore}${state.game?.poker == null ? "" : " Chips"}',
                  ),
                ),
              ),
            ),
          // Passes the room code on and lets a TV in (#228).
          if (context.read<PlayerSessionCubit>().hostUri case final room?
              when state.playerId != null && roomCodeOf(room) != null)
            IconButton(
              key: const ValueKey('player-room-code'),
              tooltip: context.tr('Raum-Code und TV'),
              icon: const Icon(Icons.qr_code_2),
              onPressed: () => unawaited(showRoomCode(context, room)),
            ),
          // The TV view beside the controls, where the window has room.
          if (state.playerId != null &&
              state.game != null &&
              stageFits(_bodySize(context)))
            const StageToggleButton(),
          // Who plays along (#142), at the top and away from the answers.
          if (state.playerId != null && state.game != null)
            PlayerRosterButton(game: state.game!),
          if (state.playerId != null ||
              state.isChoosingTeam ||
              state.status == QuizClientStatus.connecting ||
              state.status == QuizClientStatus.reconnecting)
            IconButton(
              tooltip: context.tr("Leave"),
              icon: const Icon(Icons.logout),
              onPressed: () => context.read<PlayerSessionCubit>().disconnect(),
            ),
        ],
      ),
      body: SessionMediaAccess(
        baseUri: state.playerId == null
            ? null
            : context.read<PlayerSessionCubit>().mediaBaseUri,
        preloader: context.read<PlayerSessionCubit>().preloader,
        child: GameSounds(
          game: state.playerId == null ? null : state.game,
          connected: state.isConnected,
          hostNowMicros: context.read<PlayerSessionCubit>().hostNowMicros,
          child: SessionNotifications(
            game: state.game,
            playerId: state.playerId,
            child: SafeArea(
              child: PlayerGameColumn(
                state: state,
                inlineRosterToggle: false,
                header: [
                  ConnectionStatusView(status: state.status),
                  SlowConnectionHint(
                    trying:
                        (state.status == QuizClientStatus.connecting ||
                            state.status == QuizClientStatus.reconnecting) &&
                        !state.isChoosingTeam &&
                        state.joinQueue == null &&
                        !state.waitingForApproval,
                    address: context.read<PlayerSessionCubit>().hostUri,
                  ),
                  // Many devices join at once (#152): the place in the line.
                  if (state.joinQueue case final queue?)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        QuizmoSpace.lg,
                        0,
                        QuizmoSpace.lg,
                        QuizmoSpace.sm,
                      ),
                      child: JoinQueueNotice(queue),
                    ),
                  // The join form and the team choice show their error
                  // next to the action it belongs to.
                  if (!state.isConnected &&
                      state.error != null &&
                      state.error != ConnectionStatusView.reconnectingMessage &&
                      (state.playerId != null || state.waitingForApproval))
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        QuizmoSpace.lg,
                        0,
                        QuizmoSpace.lg,
                        QuizmoSpace.sm,
                      ),
                      child: _ErrorNotice(context.tr(state.error!)),
                    ),
                ],
                notJoined: state.waitingForApproval
                    ? Center(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(QuizmoSpace.xl),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 440),
                            child: Card(
                              child: Padding(
                                padding: const EdgeInsets.all(QuizmoSpace.xl),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.how_to_reg_outlined,
                                      size: 48,
                                      color: scheme.tertiary,
                                    ),
                                    const SizedBox(height: QuizmoSpace.lg),
                                    Text(
                                      context.tr(
                                        'Waiting for host approval. You are not in the game yet.',
                                      ),
                                      textAlign: TextAlign.center,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium,
                                    ),
                                    const SizedBox(height: QuizmoSpace.lg),
                                    TextButton(
                                      onPressed: () => context
                                          .read<PlayerSessionCubit>()
                                          .disconnect(),
                                      child: Text(context.tr('Cancel')),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      )
                    : state.isChoosingTeam
                    ? TeamJoinView(
                        lobby: state.lobby!,
                        busy: state.status == QuizClientStatus.connecting,
                        error: state.error,
                        onJoin: (id, code) => context
                            .read<PlayerSessionCubit>()
                            .joinTeam(teamId: id, joinCode: code),
                        onCreate: (name, code) => context
                            .read<PlayerSessionCubit>()
                            .joinTeam(newTeamName: name, joinCode: code),
                        onBack: () =>
                            context.read<PlayerSessionCubit>().disconnect(),
                      )
                    : _JoinForm(
                        state: state,
                        initialHostUri: widget.initialHostUri,
                        restoresSession: widget.restoresSession,
                      ),
              ),
            ),
          ),
        ),
      ),
    );
    return TweenAnimationBuilder<double>(
      tween: Tween(end: lobby ? 1 : 0),
      duration: QuizmoMotion.of(context, QuizmoMotion.slow),
      curve: QuizmoMotion.move,
      builder: (context, light, child) =>
          QuizmoBackdrop(intensity: light, child: child!),
      child: scaffold,
    );
  }
}

/// The room below the app bar.
Size _bodySize(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  return Size(size.width, size.height - kToolbarHeight);
}

/// Whether [state] is before or between the questions of a game: joining,
/// choosing a team or waiting for the quizmaster.
bool _inLobby(PlayerSessionState state) {
  final game = state.game;
  if (state.playerId == null || game == null) return true;
  return game.round.question == null &&
      game.jeopardy == null &&
      !game.showsSlide &&
      !game.isFinished &&
      !game.showFinalReview &&
      !(game.poker?.questionHidden ?? false);
}

/// What went wrong and, in the words of the message, what to do: a tinted
/// box with an icon, read out when it appears.
class _ErrorNotice extends StatelessWidget {
  const _ErrorNotice(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.errorContainer,
          borderRadius: BorderRadius.circular(QuizmoRadius.md),
        ),
        child: Padding(
          padding: const EdgeInsets.all(QuizmoSpace.md),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.error_outline,
                size: 20,
                color: scheme.onErrorContainer,
              ),
              const SizedBox(width: QuizmoSpace.sm),
              Expanded(
                child: Text(
                  message,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onErrorContainer,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _JoinForm extends StatefulWidget {
  const _JoinForm({
    required this.state,
    required this.restoresSession,
    this.initialHostUri,
  });

  final PlayerSessionState state;
  final Uri? initialHostUri;
  final bool restoresSession;

  @override
  State<_JoinForm> createState() => _JoinFormState();
}

class _JoinFormState extends State<_JoinForm> {
  late final TextEditingController _hostController;
  late final TextEditingController _nameController;
  final _formKey = GlobalKey<FormState>();
  final _hostKey = GlobalKey<FormFieldState<String>>();

  @override
  void initState() {
    super.initState();
    _hostController = TextEditingController(text: _defaultHost());
    _nameController = TextEditingController();
  }

  /// Whether an invitation link brought this browser here.
  static final bool _invitedInBrowser =
      kIsWeb &&
      (isInternetSession(Uri.base) ||
          Uri.base.queryParameters.containsKey('session'));

  /// Guesses a sensible default host address.
  ///
  /// When the page was served by the embedded host itself — the normal case for
  /// a guest who just opened the LAN address — its own origin *is* the host,
  /// port included. `?host=` still wins so a ready-made join link can point at
  /// a different device, and a dev server on port 5xxx falls back to the
  /// default host port.
  String _defaultHost() {
    if (widget.initialHostUri != null) {
      // The host of the last game may be long gone or have a new address.
      _autoFilled = widget.restoresSession;
      return widget.initialHostUri.toString();
    }
    final fromQuery = Uri.base.queryParameters['host'];
    if (fromQuery != null && fromQuery.isNotEmpty) return fromQuery;
    if (kIsWeb) {
      return sessionUri(Uri.base).toString();
    }
    // An app knows no host yet. Never guess this device's own loopback
    // address: on a guest device it points at the guest itself and the join
    // fails with "no connection". The LAN search fills in a single host.
    _autoFilled = true;
    return '';
  }

  /// Whether the host field still holds a value nobody chose (empty, the
  /// host of the last game, or the one host the LAN search found); only then
  /// may the search replace it.
  bool _autoFilled = false;

  /// Clears the address of a host that stayed away. The search starts over
  /// every 20 seconds and knows no host for a moment then; without the wait
  /// the address vanished under the finger of whoever was joining.
  Timer? _hostGone;
  static const _hostGoneAfter = Duration(seconds: 8);

  void _reachableHostsChanged(List<Uri> hosts) {
    if (hosts.isEmpty) {
      _hostGone ??= Timer(_hostGoneAfter, () {
        _hostGone = null;
        if (mounted) _fillHost(const []);
      });
      return;
    }
    _hostGone?.cancel();
    _hostGone = null;
    _fillHost(hosts);
  }

  void _fillHost(List<Uri> hosts) {
    if (!_autoFilled) return;
    // The search does not know the host of the last game (it may even be on
    // the internet), so finding nothing says nothing about it.
    if (hosts.isEmpty &&
        widget.restoresSession &&
        _hostController.text == widget.initialHostUri.toString()) {
      return;
    }
    final next = lanAutoFill(
      current: _hostController.text.trim(),
      hosts: hosts,
    );
    if (next != null) _hostController.text = next;
  }

  @override
  void dispose() {
    _hostGone?.cancel();
    _hostController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  /// Opens the read-only TV view for the entered host instead of joining.
  ///
  /// Only the host field is validated: a spectator needs neither a name nor a
  /// team, and never shows up in the roster.
  void _spectate() {
    final uri = parseHostAddress(_hostController.text);
    if (uri == null) {
      _hostKey.currentState?.validate();
      return;
    }
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => TvPage(hostUri: uri)));
  }

  /// A room code can be entered wherever the device might join an encrypted
  /// room: in the apps always, in a browser when its page is an internet
  /// room.
  static final bool _takesRoomCode = !kIsWeb || isInternetSession(Uri.base);

  /// Reads the room code; in the apps it also names the room.
  Future<Uri?> _enterRoomCode() async {
    final typed = parseHostAddress(_hostController.text);
    final entered = await enterRoomCode(
      context,
      room: typed != null && (kIsWeb || lacksRoomCode(typed)) ? typed : null,
    );
    if (entered == null || !mounted) return null;
    _autoFilled = false;
    if (typed == null ||
        !isInternetSession(typed) ||
        typed.origin != entered.origin ||
        typed.pathSegments[1] != entered.pathSegments[1] ||
        entered.queryParameters.containsKey(kAccessKeyParameter) &&
            !typed.queryParameters.containsKey(kAccessKeyParameter)) {
      _hostController.text = entered.toString();
    }
    setState(() => _codeEntered = true);
    _hostKey.currentState?.validate();
    return entered;
  }

  bool _codeEntered = false;

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    var uri = parseHostAddress(_hostController.text)!;
    await RoomKeys.load();
    if (!mounted) return;
    // Asked before the server hears the name.
    if (lacksRoomCode(uri)) {
      final entered = await _enterRoomCode();
      if (entered == null) return;
      uri = entered;
    }
    if (!mounted) return;
    await context.read<PlayerSessionCubit>().connect(
      baseUri: uri,
      name: cleanDisplayName(_nameController.text),
      lobbyOnly: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Only a join the player started makes the form wait. While the app looks
    // for the last game (`reconnecting`), which may never come back, joining
    // another one stays possible.
    final isBusy = widget.state.status == QuizClientStatus.connecting;
    final lastHost = widget.state.status == QuizClientStatus.reconnecting
        ? context.read<PlayerSessionCubit>().hostUri
        : null;

    final scheme = theme.colorScheme;
    // The one main action of the screen, tall enough for a thumb.
    final submit = FilledButton.icon(
      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
      onPressed: isBusy ? null : _submit,
      icon: isBusy
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.login),
      label: Text(
        isBusy
            ? context.tr("Verbindung wird hergestellt …")
            : context.tr("Weiter zur Teamauswahl"),
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        // On a phone the main action is pinned to the bottom edge (thumb
        // zone, right above the keyboard); the form scrolls above it.
        final pinned =
            !formFactorOf(context).isWide && constraints.maxHeight >= 400;
        return Column(
          children: [
            // The awning over the entrance; not where every pixel counts.
            if (constraints.maxHeight >= 400) const AwningBand(),
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(QuizmoSpace.xl),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: Form(
                      key: _formKey,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            context.tr("Join a session"),
                            style: theme.textTheme.displaySmall,
                          ),
                          const SizedBox(height: QuizmoSpace.sm),
                          Text(
                            context.tr(
                              _invitedInBrowser
                                  ? 'Gib deinen Namen ein, dann bist du dabei.'
                                  : "Enter the address shown on the quizmaster dashboard.",
                            ),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          if (lastHost != null) ...[
                            const SizedBox(height: QuizmoSpace.md),
                            Text(
                              context.tr(
                                'Quizmo sucht noch dein letztes Spiel ({0}). Du kannst trotzdem einem anderen beitreten.',
                                [lastHost.authority],
                              ),
                              key: const ValueKey('looking-for-last-game'),
                              style: theme.textTheme.bodyMedium,
                            ),
                          ],
                          const SizedBox(height: QuizmoSpace.xl),
                          // First what only the guest knows: the name.
                          TextFormField(
                            controller: _nameController,
                            textInputAction: TextInputAction.done,
                            textCapitalization: TextCapitalization.words,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontSize: 18,
                            ),
                            decoration: InputDecoration(
                              labelText: context.tr("Your name"),
                              prefixIcon: const Icon(Icons.badge_outlined),
                              isDense: false,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: QuizmoSpace.lg,
                                vertical: QuizmoSpace.lg,
                              ),
                            ),
                            maxLength: maxDisplayNameLength,
                            validator: (value) =>
                                (value?.trim().isEmpty ?? true)
                                ? context.tr("Pick a name")
                                : switch (displayNameProblem(
                                    cleanDisplayName(value!),
                                  )) {
                                    final problem? => context.tr(
                                      problem.message,
                                    ),
                                    null => null,
                                  },
                            onFieldSubmitted: (_) => _submit(),
                          ),
                          const AvatarJoinSwitch(),
                          const SizedBox(height: QuizmoSpace.sm),
                          // Then where to: usually filled in already.
                          // An invitation link in a browser names the game
                          // already, and a browser cannot search the LAN.
                          if (!_invitedInBrowser)
                            LanHostList(
                              busy: isBusy,
                              onSelected: (uri) {
                                _autoFilled = false;
                                _hostController.text = uri.toString();
                                _hostKey.currentState?.validate();
                              },
                              onReachableHosts: _reachableHostsChanged,
                            ),
                          TextFormField(
                            key: _hostKey,
                            controller: _hostController,
                            keyboardType: TextInputType.url,
                            onChanged: (_) => _autoFilled = false,
                            decoration: InputDecoration(
                              labelText: context.tr("Host address"),
                              prefixIcon: const Icon(Icons.lan_outlined),
                              helperText: context.tr(
                                "for example http://192.168.1.42:8080",
                              ),
                            ),
                            validator: (value) {
                              if (parseHostAddress(value ?? '') == null) {
                                return context.tr(
                                  "Enter a full URL including http://",
                                );
                              }
                              return null;
                            },
                          ),
                          if (_takesRoomCode) ...[
                            const SizedBox(height: QuizmoSpace.sm),
                            if (_codeEntered && !widget.state.needsRoomCode)
                              Padding(
                                padding: const EdgeInsets.only(
                                  bottom: QuizmoSpace.xs,
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.lock_outline,
                                      size: 18,
                                      color: QuizmoColors.of(context).success,
                                    ),
                                    const SizedBox(width: QuizmoSpace.sm),
                                    Expanded(
                                      child: Text(
                                        context.tr(
                                          'Raum-Code übernommen. Gib deinen Namen ein und tritt bei.',
                                        ),
                                        key: const ValueKey(
                                          'room-code-entered',
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            OutlinedButton.icon(
                              key: const ValueKey('enter-room-code'),
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size.fromHeight(48),
                              ),
                              onPressed: isBusy
                                  ? null
                                  : () => unawaited(_enterRoomCode()),
                              icon: const Icon(Icons.qr_code_2),
                              label: Text(context.tr('Raum-Code einfügen')),
                            ),
                          ],
                          if (widget.state.error case final error?) ...[
                            const SizedBox(height: QuizmoSpace.lg),
                            _ErrorNotice(context.tr(error)),
                          ],
                          if (!pinned) ...[
                            const SizedBox(height: QuizmoSpace.xl),
                            submit,
                          ],
                          const SizedBox(height: QuizmoSpace.lg),
                          // The side path stays quiet next to the main one.
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              minimumSize: const Size.fromHeight(48),
                            ),
                            onPressed: isBusy ? null : _spectate,
                            icon: const Icon(Icons.tv),
                            label: Text(context.tr("Just watch (TV view)")),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (pinned)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  QuizmoSpace.xl,
                  QuizmoSpace.sm,
                  QuizmoSpace.xl,
                  QuizmoSpace.lg,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: submit,
                ),
              ),
          ],
        );
      },
    );
  }
}

class _GameBoard extends StatelessWidget {
  const _GameBoard({
    required this.state,
    required this.controlsKey,
    this.staged = false,
    this.footer,
  });

  final PlayerSessionState state;

  /// Keeps what the player typed when the page changes its layout.
  final GlobalKey controlsKey;

  /// Whether the TV view stands beside the controls; [footer] then belongs
  /// below the controls.
  final bool staged;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final game = state.game;
    if (staged && game!.meme == null) return _staged(context, game);
    // The reaction game of the lobby (#174), before every kind of quiz.
    if (game?.warmup != null) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(QuizmoSpace.xl),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: WarmupPlayerView(
              game: game!,
              playerId: state.playerId,
              onPress: context.read<PlayerSessionCubit>().pressWarmup,
            ),
          ),
        ),
      );
    }
    // A Meme-Party has its own views, loaded when needed (#116).
    if (game?.meme != null) {
      // Once loaded the view is built directly; until then one shared future
      // (a new one per snapshot would rebuild the view and scroll it back to
      // the top).
      Widget view() => meme_player.MemePlayerView(
        key: controlsKey,
        state: state,
        staged: staged,
        footer: footer,
      );
      if (_memeViewsLoaded) return view();
      return FutureBuilder<void>(
        future: _memeViews ??= meme_player.loadLibrary().then(
          (_) => _memeViewsLoaded = true,
        ),
        builder: (context, snapshot) =>
            snapshot.connectionState == ConnectionState.done
            ? view()
            : const Center(child: CircularProgressIndicator()),
      );
    }
    final isWide = formFactorOf(context).isWide;
    final stage = _questionColumn(context);

    if (game == null || !isWide) return stage;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(flex: 3, child: stage),
        SizedBox(
          width: 300,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                PanelCard(
                  title: game.poker == null
                      ? context.tr("Standings")
                      : context.tr("Pokerchips"),
                  icon: Icons.leaderboard_outlined,
                  child: game.resultsHidden
                      ? Text(
                          context.tr('Punktestand bis zum Quizende verborgen.'),
                        )
                      : ScoreboardView(
                          game: game,
                          highlightPlayerId: state.playerId,
                        ),
                ),
                const SizedBox(height: 16),
                PanelCard(
                  title: context.tr("Connection"),
                  icon: Icons.wifi_tethering,
                  child: Column(
                    children: [
                      _MeasuredClock(
                        builder: (context, offset, roundTrip) => InfoRow(
                          label: context.tr("Latency"),
                          value: roundTrip == 0
                              ? '—'
                              : formatMicrosAsMillis(roundTrip ~/ 2),
                        ),
                      ),
                      _MeasuredClock(
                        builder: (context, offset, roundTrip) => InfoRow(
                          label: context.tr("Clock offset"),
                          value: formatSignedMicrosAsMillis(offset),
                        ),
                      ),
                      InfoRow(
                        label: context.tr("Player"),
                        value: state.me?.name ?? '—',
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// The question with its answers in one readable column. [extra] stands
  /// below it, inside the scrolling part.
  Widget _questionColumn(BuildContext context, {Widget? extra}) {
    final game = state.game;
    final beside = StageBeside.of(context);
    final teamId = state.me?.teamId;
    final timed =
        game != null &&
        // The stage has the clock; only the extra time of a joker is news.
        (!beside ||
            (game.jokers?.extraTimeFor(teamId) ?? Duration.zero) >
                Duration.zero) &&
        remainingAnswerTime(
              game,
              context.read<PlayerSessionCubit>().hostNowMicros(),
            ) !=
            null;

    return LayoutBuilder(
      builder: (context, constraints) => _withBuzzerDock(
        context,
        constraints,
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: 20,
            vertical: constraints.maxHeight < 160 ? 0 : 20,
          ),
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: _hasVisualMedia(game) ? 900 : 560,
              ),
              // The countdown floats above the question: on a phone the answers
              // often need scrolling, and the clock must stay in sight.
              child: Stack(
                children: [
                  SingleChildScrollView(
                    child: Padding(
                      padding: EdgeInsets.only(
                        top: timed ? RoundCountdown.floatingHeight : 0,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _QuestionStage(key: controlsKey, state: state),
                          ?extra,
                        ],
                      ),
                    ),
                  ),
                  if (game != null && (timed || !beside))
                    PositionedDirectional(
                      top: 0,
                      start: 0,
                      end: 0,
                      child: RoundCountdown(
                        game: game,
                        floating: true,
                        hostNowMicros: context
                            .read<PlayerSessionCubit>()
                            .hostNowMicros,
                        teamId: teamId,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The page of a player at a computer: the TV view large, the own controls
  /// and the standings beside it.
  Widget _staged(BuildContext context, GameState game) {
    final standings = StageStandings(state: state);
    if (_answersOnStage(state)) {
      // A map or a picture needs the large side itself; the TV view comes
      // back with the solution.
      return StagedLayout(
        footer: footer,
        stage: _questionColumn(context),
        controls: SingleChildScrollView(
          padding: const EdgeInsets.all(QuizmoSpace.lg),
          child: standings,
        ),
      );
    }
    final cubit = context.read<PlayerSessionCubit>();
    return StageBeside(
      child: StagedLayout(
        footer: footer,
        stage: PlayerStage(
          state: state,
          onPickQuestion: mayPickOnBoard(state)
              ? cubit.selectJeopardyCell
              : null,
        ),
        controls: game.warmup != null
            ? SingleChildScrollView(
                padding: const EdgeInsets.all(QuizmoSpace.xl),
                child: WarmupPlayerView(
                  game: game,
                  playerId: state.playerId,
                  onPress: cubit.pressWarmup,
                ),
              )
            : Builder(
                builder: (context) =>
                    _questionColumn(context, extra: standings),
              ),
      ),
    );
  }

  /// Whether the player answers on the picture of the question itself: the
  /// controls then take the place of the TV view until the reveal.
  static bool _answersOnStage(PlayerSessionState state) {
    final game = state.game!;
    final question = game.round.question;
    if (question == null ||
        game.warmup != null ||
        game.showsSlide ||
        game.showFinalReview ||
        (game.poker?.questionHidden ?? false) ||
        (game.poker?.betting ?? false) ||
        state.roundStatus == RoundStatus.revealed ||
        game.resultsHidden && game.completedQuestionIds.contains(question.id)) {
      return false;
    }
    return _answeredOnPicture(question);
  }
}

/// Whether [question] is answered on a map or a picture, which need room.
bool _answeredOnPicture(Question question) => switch (question) {
  LocationQuestion() || ImagePinQuestion() || CreativeQuestion() => true,
  MultipleChoiceQuestion() ||
  ShortAnswerQuestion() ||
  OrderingQuestion() ||
  MatchingQuestion() ||
  EstimationQuestion() ||
  TrueFalseQuestion() ||
  BuzzerQuestion() => false,
};

/// Whether this player picks the next field of the Jeopardy board now.
bool mayPickOnBoard(PlayerSessionState state) {
  final game = state.game;
  final jeopardy = game?.jeopardy;
  return game != null &&
      jeopardy != null &&
      state.isConnected &&
      game.mayPickQuestion(state.playerId) &&
      jeopardy.pendingDailyDoubleId == null &&
      jeopardy.pendingPickQuestionId == null &&
      (game.round.status == RoundStatus.idle ||
          game.round.status == RoundStatus.revealed);
}

extension on _GameBoard {
  /// Pins the buzzer of an open buzzer question outside the scrolling
  /// [content] (#58): below it in portrait, beside it in landscape, so it is
  /// always on screen whatever the text and media above it need.
  Widget _withBuzzerDock(
    BuildContext context,
    BoxConstraints constraints,
    Widget content,
  ) {
    final game = state.game;
    if (game == null || !buzzerDocked(state)) return content;
    final side = constraints.maxWidth > constraints.maxHeight * 1.2;
    // At a computer the space bar is the fastest buzzer.
    final atComputer = StageBeside.of(context);
    BuzzerDock dock({bool autofocus = false}) => BuzzerDock(
      edge: BuzzerDock.edgeFor(constraints.biggest, side: side),
      beside: side,
      pad: BuzzerPad(
        round: game.round,
        playerId: state.playerId,
        hasBuzzed: state.hasBuzzed,
        onBuzz: context.read<PlayerSessionCubit>().buzz,
        autofocus: autofocus,
        enabled:
            state.isConnected &&
            state.mayAnswerQuestion &&
            (game.poker == null || state.mayAnswerPoker),
      ),
    );
    if (!side) {
      // Portrait (phones): the thumb zone at the bottom.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: content),
          if (atComputer)
            _SpaceBarHint(
              builder: (context, autofocus) => dock(autofocus: autofocus),
            )
          else
            dock(),
        ],
      );
    }
    // Landscape is used with a mouse: the buzzer stands right next to the
    // question, in the same centred column, not at the far edge.
    final beside = dock();
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: (_hasVisualMedia(game) ? 900 : 560) + 40 + beside.width,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: content),
            beside,
          ],
        ),
      ),
    );
  }
}

/// Gives the buzzer the keys of a computer and says below it that the space
/// bar works, as long as it does.
class _SpaceBarHint extends StatefulWidget {
  const _SpaceBarHint({required this.builder});

  /// Builds the buzzer; it asks for the focus when `autofocus` is set.
  final Widget Function(BuildContext context, bool autofocus) builder;

  @override
  State<_SpaceBarHint> createState() => _SpaceBarHintState();
}

class _SpaceBarHintState extends State<_SpaceBarHint> {
  bool _focused = false;

  /// Whoever was writing when the question arrived goes on typing for a
  /// moment, and the chat closes under them: the next space must not buzz.
  late final bool _writing =
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<EditableText>() !=
      null;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onFocusChange: (focused) => setState(() => _focused = focused),
          child: widget.builder(context, !_writing),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: QuizmoSpace.md),
          // The slot stays, so the buzzer does not jump.
          child: Visibility.maintain(
            visible: _focused,
            child: Text(
              context.tr('Oder drück die Leertaste.'),
              key: const ValueKey('buzzer-space-hint'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Whether the buzzer of the question on stage sits in the [BuzzerDock]
/// instead of the scrolling question: while a buzzer question is open on
/// stage, not during a slide, poker betting or after the reveal.
bool buzzerDocked(PlayerSessionState state) {
  final game = state.game;
  final question = state.question;
  if (game == null || question is! BuzzerQuestion) return false;
  if (state.roundStatus == RoundStatus.revealed) return false;
  if (game.showFinalReview || game.showsSlide) return false;
  if (game.poker case final poker? when poker.betting || poker.questionHidden) {
    return false;
  }
  if (game.resultsHidden && game.completedQuestionIds.contains(question.id)) {
    return false;
  }
  return true;
}

/// Everything a joined player sees: submission status, the device test of
/// the tech check, the running game and finally the final page with the
/// protocol download.
///
/// The real [PlayerPage] and the quiz preview ([LocalPlayerBoard]) both use
/// this widget, so the preview can never drift from what players get.
/// Callers only add their own [header] rows and the [notJoined] screen.
class PlayerGameColumn extends StatefulWidget {
  /// Creates the column.
  const PlayerGameColumn({
    required this.state,
    this.header = const [],
    this.notJoined = const SizedBox.shrink(),
    this.inlineRosterToggle = true,
    super.key,
  });

  /// Whether the column shows the toggle of the player list (#142) itself;
  /// the player page puts it into its app bar instead.
  final bool inlineRosterToggle;

  /// The player session.
  final PlayerSessionState state;

  /// Rows above the shared content (e.g. the connection status).
  final List<Widget> header;

  /// Shown while the device has not joined a game yet.
  final Widget notJoined;

  @override
  State<PlayerGameColumn> createState() => _PlayerGameColumnState();
}

class _PlayerGameColumnState extends State<PlayerGameColumn> {
  PlayerSessionState get state => widget.state;

  /// They keep a half typed answer or message when the window or the choice
  /// of the player moves them to the other side.
  final _controls = GlobalKey(debugLabel: 'player-controls');
  final _social = GlobalKey(debugLabel: 'player-social');

  @override
  void initState() {
    super.initState();
    unawaited(StageSettings.instance.load());
  }

  @override
  Widget build(BuildContext context) => HostClock(
    nowMicros: context.read<PlayerSessionCubit>().hostNowMicros,
    child: AvatarScope(
      players: state.game?.players ?? const {},
      bytesOf: AvatarScope.bytesOfContext(context),
      child: _column(context),
    ),
  );

  Widget _column(BuildContext context) {
    // The quiz design (#97); the preview has no scaffold of its own, so the
    // column paints the background itself.
    return QuizDesignTheme.of(
      state.game,
      followDevice: true,
      child: Builder(
        builder: (context) => !QuizDesignTheme.themedOf(context)
            ? _content(context)
            // A Material, so list tiles inside paint their ink on it.
            : Material(
                color: Theme.of(context).colorScheme.surface,
                child: _content(context),
              ),
      ),
    );
  }

  Widget _content(BuildContext context) => BuzzerHoldBuilder(
    round: state.game?.round ?? const RoundState(),
    builder: _signalled,
  );

  Widget _signalled(BuildContext context, bool held) => YourTurnSignal(
    state: state,
    held: held,
    child: PlayerReactionLayer(
      reactions: context.read<PlayerSessionCubit>().reactions,
      child: Column(
        children: [
          ...widget.header,
          // Who plays along (#142): hidden until asked for, at the top and
          // away from the answer buttons.
          if (state.playerId != null && state.game != null)
            PlayerRoster(
              game: state.game!,
              playerId: state.playerId,
              inlineToggle: widget.inlineRosterToggle,
            ),
          SubmissionStatusView(state: state),
          if (state.deviceCheckId != null && state.isConnected)
            const DeviceCheckBanner(),
          if (state.logCollected &&
              state.playerId != null &&
              state.game != null &&
              (!state.game!.isStarted || state.game!.isOver))
            const DiagnosticsNotice(),
          Expanded(
            child: state.playerId == null || state.game == null
                ? widget.notJoined
                : ListenableBuilder(
                    listenable: StageSettings.instance.choice,
                    builder: (context, _) => LayoutBuilder(
                      builder: (context, constraints) =>
                          _game(context, fits: stageFits(constraints.biggest)),
                    ),
                  ),
          ),
        ],
      ),
    ),
  );

  /// The running game or its end, on a computer with the TV view beside it.
  Widget _game(BuildContext context, {required bool fits}) {
    final staged = fits && StageSettings.instance.visible;
    // Also on the final page: the chat is open there.
    final social = SocialBar(key: _social, state: state);
    final Widget page;
    if (state.game!.isFinished && state.game!.protocol != null) {
      // Stays usable after the host closed the room.
      final end = PlayerFinalPage(
        key: _controls,
        game: state.game!,
        playerId: state.playerId,
        ratings: state.answers?.ratings ?? const {},
        onRate: state.isConnected
            ? context.read<PlayerSessionCubit>().rateQuestion
            : null,
      );
      page = staged
          ? StageBeside(
              child: StagedLayout(
                stage: PlayerStage(state: state),
                controls: end,
                footer: social,
              ),
            )
          : end;
    } else {
      page = AbsorbPointer(
        absorbing: !state.isConnected,
        child: _GameBoard(
          state: state,
          controlsKey: _controls,
          staged: staged,
          footer: staged ? social : null,
        ),
      );
    }
    return Column(
      children: [
        // The preview has no app bar for the switch.
        if (fits && widget.inlineRosterToggle)
          const Align(
            alignment: Alignment.centerRight,
            child: StageToggleButton(),
          ),
        Expanded(child: page),
        if (!staged) social,
      ],
    );
  }
}

/// The player view of the quiz preview: the same [PlayerGameColumn] and
/// notifications as on a real player device.
class LocalPlayerBoard extends StatelessWidget {
  const LocalPlayerBoard({super.key});

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<PlayerSessionCubit, PlayerSessionState>(
        builder: (context, state) => SessionNotifications(
          game: state.game,
          playerId: state.playerId,
          child: PlayerGameColumn(state: state),
        ),
      );
}

/// Loads the Meme-Party views once (#116).
Future<void>? _memeViews;
bool _memeViewsLoaded = false;

/// Whether something on stage gains from a wider column.
bool _hasVisualMedia(GameState? game) {
  if (game == null) return false;
  bool visual(MediaAttachment media) => switch (media) {
    ImageAttachment() || VideoAttachment() || GeoAttachment() => true,
    AudioAttachment() || CodeAttachment() => false,
  };
  if (game.showsSlide) return game.activeSlide!.media.any(visual);
  final question = game.round.question;
  return question != null &&
      [
        ...question.media,
        ...question.solutionMedia,
        for (final hint in game.round.shownHints) ...hint.media,
      ].any(visual);
}

class _QuestionStage extends StatelessWidget {
  const _QuestionStage({required this.state, super.key});

  final PlayerSessionState state;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final question = state.question;
    final jeopardy = state.game?.jeopardy;
    // The TV view next to it shows the question, its media, the solution and
    // everybody's answers already.
    final beside = StageBeside.of(context);

    if (state.game case final game? when game.showFinalReview) {
      return QuizReviewView(
        game: game,
        playerId: state.playerId,
        mediaBaseUri: context.read<PlayerSessionCubit>().mediaBaseUri,
      );
    }
    if (state.game case final game?
        when game.resultsHidden &&
            game.completedQuestionIds.contains(question?.id)) {
      if (beside) return const SizedBox.shrink();
      return Text(
        context.tr('Frage abgeschlossen. Die Auflösung folgt am Quizende.'),
        style: theme.textTheme.titleLarge,
      );
    }

    if (state.game case final game? when game.showsSlide) {
      if (beside) return const SizedBox.shrink();
      return InfoSlideView(
        key: ValueKey('slide-${game.activeSlide!.id}'),
        slide: game.activeSlide!,
        baseUri: context.read<PlayerSessionCubit>().mediaBaseUri,
        playback: MediaPlayback.onDevice(game),
        playbackRevision: game.tvMediaRevision,
        commandRevision: game.tvMediaCommandRevision,
      );
    }

    if (state.game?.poker case final poker? when poker.questionHidden) {
      return PokerCategoryView(
        key: ValueKey('category-${state.game?.round.startedAtHostMicros}'),
        state: state,
      );
    }

    if (question == null && jeopardy != null) {
      return _PlayerBoard(state: state, jeopardy: jeopardy);
    }

    if (question == null) {
      final colors = QuizmoColors.of(context);
      final me = state.me;
      final team = state.game?.teams[me?.teamId];
      // Calm, and clear about the one thing a guest wonders: am I in?
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: QuizmoSpace.xxl),
          Text(
            context.tr("Waiting for the quizmaster…"),
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineMedium,
          ),
          const SizedBox(height: QuizmoSpace.xl),
          // The admission ticket: name and team, and the stub says "in".
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            // A ticket needs room; a pane that is still opening has none.
            child: LayoutBuilder(
              builder: (context, box) => box.maxWidth < 200
                  ? const SizedBox.shrink()
                  : TicketCard(
                      axis: Axis.horizontal,
                      stubExtent: 84,
                      color: theme.colorScheme.surfaceContainerHigh,
                      stub: DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.successContainer,
                          shape: BoxShape.circle,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(QuizmoSpace.sm),
                          child: Icon(
                            Icons.how_to_reg,
                            size: 32,
                            color: colors.onSuccessContainer,
                          ),
                        ),
                      ),
                      child: me == null
                          ? const SizedBox(height: 48)
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  me.name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleLarge,
                                ),
                                if (team != null) ...[
                                  const SizedBox(height: QuizmoSpace.xs),
                                  Row(
                                    children: [
                                      Container(
                                        width: 12,
                                        height: 12,
                                        decoration: BoxDecoration(
                                          color: paintedTeamColor(
                                            context,
                                            team.colorValue,
                                          ),
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      const SizedBox(width: QuizmoSpace.sm),
                                      Flexible(
                                        child: Text(
                                          team.name,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.titleSmall
                                              ?.copyWith(
                                                color: theme
                                                    .colorScheme
                                                    .onSurfaceVariant,
                                              ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                    ),
            ),
          ),
          const SizedBox(height: QuizmoSpace.lg),
          _MeasuredClock(
            builder: (context, offset, roundTrip) => Text(
              roundTrip == 0
                  ? context.tr("Clock sync pending")
                  : context.tr("Clock synced · latency {0}", [
                      formatMicrosAsMillis(roundTrip ~/ 2),
                    ]),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(height: QuizmoSpace.lg),
          const MediaPreloadView(),
        ],
      );
    }

    final cubit = context.read<PlayerSessionCubit>();
    if (state.game?.poker case final poker? when poker.betting) {
      return PokerWagerView(
        key: ValueKey(question.id),
        state: state,
        onWager: cubit.placePokerWager,
      );
    }

    // Exhaustive switch over the sealed `Question` hierarchy: adding a new
    // question type makes this line fail to compile until it has a renderer.
    final enabled = state.mayEditAnswer;
    final submitted = state.lastSubmittedOptionId != null;
    final myAnswer =
        state.answers?.own ?? state.game?.round.answers[state.playerId];
    final team = state.sharesTeamAnswer
        ? TeamAnswerMode(valid: state.answers?.valid, own: state.answers?.own)
        : null;
    final input = switch (question) {
      MultipleChoiceQuestion() => MultipleChoiceQuestionView(
        key: ValueKey(
          '${question.id}-${state.game?.round.startedAtHostMicros}',
        ),
        team: team,
        enabled: team == null
            ? state.isConnected && state.mayAnswerQuestion
            : enabled,
        submissionAccepted: state.submissionStatus == SubmissionStatus.accepted,
        selectedOptionIds: switch (myAnswer) {
          MultipleChoiceAnswer(:final selectedOptionIds) => selectedOptionIds,
          _ => const [],
        },
        onSubmitMultiple: cubit.chooseMultiple,
        onChanged: (optionIds) => cubit.updateDraft(
          optionIds.isEmpty
              ? null
              : (id, timestamp, offset) => MultipleChoiceAnswer(
                  playerId: id,
                  questionId: question.id,
                  clientTimestampMicros: timestamp,
                  clockOffsetMicros: offset,
                  optionIds: optionIds,
                ),
        ),
        question: question,
        status: state.roundStatus,
        selectedOptionId: state.lastSubmittedOptionId,
        onSelect: cubit.choose,
      ),
      ShortAnswerQuestion() => ShortAnswerQuestionView(
        key: ValueKey(
          '${question.id}-${state.game?.round.startedAtHostMicros}',
        ),
        team: team,
        question: question,
        enabled: enabled,
        submitted: submitted,
        onChanged: (value) => cubit.updateDraft(
          value == null
              ? null
              : (id, timestamp, offset) => ShortAnswer(
                  playerId: id,
                  questionId: question.id,
                  clientTimestampMicros: timestamp,
                  clockOffsetMicros: offset,
                  text: value,
                ),
        ),
        onSubmit: (value) => cubit.submit(
          (id, timestamp, offset) => ShortAnswer(
            playerId: id,
            questionId: question.id,
            clientTimestampMicros: timestamp,
            clockOffsetMicros: offset,
            text: value,
          ),
        ),
      ),
      OrderingQuestion() => OrderingQuestionView(
        key: ValueKey(
          '${question.id}-${state.game?.round.startedAtHostMicros}',
        ),
        team: team,
        question: question,
        enabled: enabled,
        submitted: submitted,
        onChanged: (value) => cubit.updateDraft(
          (id, timestamp, offset) => OrderingAnswer(
            playerId: id,
            questionId: question.id,
            clientTimestampMicros: timestamp,
            clockOffsetMicros: offset,
            itemIds: value,
          ),
        ),
        onSubmit: (value) => cubit.submit(
          (id, timestamp, offset) => OrderingAnswer(
            playerId: id,
            questionId: question.id,
            clientTimestampMicros: timestamp,
            clockOffsetMicros: offset,
            itemIds: value,
          ),
        ),
      ),
      MatchingQuestion() => MatchingQuestionView(
        key: ValueKey(
          '${question.id}-${state.game?.round.startedAtHostMicros}',
        ),
        team: team,
        question: question,
        enabled: enabled,
        submitted: submitted,
        onChanged: (value) => cubit.updateDraft(
          value.isEmpty
              ? null
              : (id, timestamp, offset) => MatchingAnswer(
                  playerId: id,
                  questionId: question.id,
                  clientTimestampMicros: timestamp,
                  clockOffsetMicros: offset,
                  pairs: value,
                ),
        ),
        onSubmit: (value) => cubit.submit(
          (id, timestamp, offset) => MatchingAnswer(
            playerId: id,
            questionId: question.id,
            clientTimestampMicros: timestamp,
            clockOffsetMicros: offset,
            pairs: value,
          ),
        ),
      ),
      EstimationQuestion() => EstimationQuestionView(
        key: ValueKey(
          '${question.id}-${state.game?.round.startedAtHostMicros}',
        ),
        team: team,
        question: question,
        enabled: enabled,
        submitted: submitted,
        onChanged: (value) => cubit.updateDraft(
          value == null
              ? null
              : (id, timestamp, offset) => EstimationAnswer(
                  playerId: id,
                  questionId: question.id,
                  clientTimestampMicros: timestamp,
                  clockOffsetMicros: offset,
                  value: value,
                ),
        ),
        onSubmit: (value) => cubit.submit(
          (id, timestamp, offset) => EstimationAnswer(
            playerId: id,
            questionId: question.id,
            clientTimestampMicros: timestamp,
            clockOffsetMicros: offset,
            value: value,
          ),
        ),
      ),
      TrueFalseQuestion() => TrueFalseQuestionView(
        key: ValueKey(
          '${question.id}-${state.game?.round.startedAtHostMicros}',
        ),
        chosen: switch (myAnswer) {
          TrueFalseAnswer(:final value) => value,
          _ => null,
        },
        team: team,
        question: question,
        enabled: enabled,
        submitted: submitted,
        onSubmit: (value) => cubit.submit(
          (id, timestamp, offset) => TrueFalseAnswer(
            playerId: id,
            questionId: question.id,
            clientTimestampMicros: timestamp,
            clockOffsetMicros: offset,
            value: value,
          ),
        ),
      ),
      LocationQuestion() => LocationQuestionView(
        key: ValueKey(
          '${question.id}-${state.game?.round.startedAtHostMicros}',
        ),
        team: team,
        question: question,
        enabled: enabled,
        submitted: submitted,
        onChanged: (point) => cubit.updateDraft(
          (id, timestamp, offset) => LocationAnswer(
            playerId: id,
            questionId: question.id,
            clientTimestampMicros: timestamp,
            clockOffsetMicros: offset,
            latitude: point.latitude,
            longitude: point.longitude,
          ),
        ),
        onSubmit: (point) => cubit.submit(
          (id, timestamp, offset) => LocationAnswer(
            playerId: id,
            questionId: question.id,
            clientTimestampMicros: timestamp,
            clockOffsetMicros: offset,
            latitude: point.latitude,
            longitude: point.longitude,
          ),
        ),
      ),
      CreativeQuestion() =>
        state.game?.round.gallery.isNotEmpty ?? false
            ? CreativeGallery(
                game: state.game!,
                baseUri: cubit.mediaBaseUri,
                onVote: state.game!.round.voting ? cubit.vote : null,
                votedEntryId: cubit.votedEntryId,
                ownEntryId: _ownGalleryEntry(state),
              )
            : CreativeQuestionView(
                key: ValueKey(
                  '${question.id}-${state.game?.round.startedAtHostMicros}',
                ),
                question: question,
                enabled: enabled,
                submitted: submitted || myAnswer != null,
                onSubmit: ({bytes, mimeType = 'image/png', text = ''}) =>
                    cubit.submitCreative(
                      questionId: question.id,
                      bytes: bytes,
                      mimeType: mimeType,
                      text: text,
                    ),
              ),
      ImagePinQuestion() => ImagePinQuestionView(
        key: ValueKey(
          '${question.id}-${state.game?.round.startedAtHostMicros}',
        ),
        team: team,
        question: question,
        baseUri: cubit.mediaBaseUri,
        revealRound: state.game?.round,
        enabled: enabled,
        submitted: submitted,
        onChanged: (x, y) => cubit.updateDraft(
          (id, timestamp, offset) => ImagePinAnswer(
            playerId: id,
            questionId: question.id,
            clientTimestampMicros: timestamp,
            clockOffsetMicros: offset,
            x: x,
            y: y,
          ),
        ),
        onSubmit: (x, y) => cubit.submit(
          (id, timestamp, offset) => ImagePinAnswer(
            playerId: id,
            questionId: question.id,
            clientTimestampMicros: timestamp,
            clockOffsetMicros: offset,
            x: x,
            y: y,
          ),
        ),
      ),
      BuzzerQuestion() => BuzzerQuestionView(
        showButton: !buzzerDocked(state),
        enabled: state.isConnected && state.mayAnswerQuestion,
        question: question,
        round: state.game?.round ?? RoundState.idle,
        playerId: state.playerId,
        hasBuzzed: state.hasBuzzed,
        onBuzz: cubit.buzz,
        latency: _MeasuredClock(
          builder: (context, offset, roundTrip) => LatencyBadge(
            clockOffsetMicros: offset,
            roundTripMicros: roundTrip,
          ),
        ),
      ),
    };

    // After the reveal only the solution media show; each player may
    // switch back to the media of the question (and its hints) on the own
    // device.
    final view = LocalRevealMedia(
      key: ValueKey('reveal-media-${question.id}'),
      question: question,
      status: state.roundStatus,
      hintMedia:
          state.game?.round.shownHints.any((h) => h.media.isNotEmpty) ?? false,
      builder: (context, visible, toggle) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (state.roundStatus == RoundStatus.revealed)
            _VerdictCard(
              key: ValueKey('verdict-${question.id}'),
              game: state.game!,
              playerId: state.playerId!,
            ),
          // The question leads the page. Whatever arrives later (hints,
          // status lines, media) stands below the answer controls, so that
          // it never moves them under a finger.
          if (!beside &&
              question is! MultipleChoiceQuestion &&
              question is! BuzzerQuestion) ...[
            QuizMarkdown(
              question.prompt,
              style: promptStyle(context, question),
            ),
            const SizedBox(height: QuizmoSpace.lg),
          ],
          if (state.game case final game?
              when game.round.duel != null &&
                  state.roundStatus == RoundStatus.locked)
            Padding(
              padding: const EdgeInsets.only(bottom: QuizmoSpace.lg),
              child: DuelPanel(game: game, playerId: state.playerId),
            ),
          // A locked round disables every input; without this line the player
          // only sees dead controls (for example after the timer ran out while
          // reconnecting).
          if (state.roundStatus == RoundStatus.locked &&
              ((state.game?.round.checkingLate ?? false) ||
                  question is! BuzzerQuestion &&
                      state.lastSubmittedOptionId == null))
            Padding(
              padding: const EdgeInsets.only(bottom: QuizmoSpace.md),
              child: Row(
                children: [
                  Icon(
                    (state.game?.round.checkingLate ?? false)
                        ? Icons.hourglass_bottom
                        : Icons.lock_clock,
                    size: 20,
                    color: theme.colorScheme.error,
                  ),
                  const SizedBox(width: QuizmoSpace.sm),
                  Expanded(
                    child: Text(
                      (state.game?.round.checkingLate ?? false)
                          ? context.tr(
                              'Zeit abgelaufen, letzte Antworten werden geprüft',
                            )
                          : context.tr('Antworten sind geschlossen.'),
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (state.game?.round.answerDeadlineMicros case final deadline?)
            AnswerCountdownBanner(
              deadlineMicros: deadline,
              hostNowMicros: cubit.hostNowMicros,
            ),
          // Only the input is locked for a team that sits out or was
          // settled; media (and their zoom) stay usable.
          if (beside &&
              state.roundStatus == RoundStatus.revealed &&
              _answeredOnPicture(question))
            // The stage shows everybody's marks and works with names.
            const SizedBox.shrink()
          else if (state.game?.poker == null)
            input
          else
            AbsorbPointer(absorbing: !state.mayAnswerPoker, child: input),
          AdoptedAnswerCard(state: state),
          TeamAnswerCard(state: state, onResend: cubit.resend),
          TeamInputsView(state: state, hostNowMicros: cubit.hostNowMicros),
          if (state.roundStatus != RoundStatus.revealed &&
              question is! BuzzerQuestion)
            AwaitingHostCard(state: state),
          // Below the answers: a new hint must not move them under a finger.
          if (state.game case final game?)
            PlayerHintsView(
              key: ValueKey('hints-${question.id}'),
              game: game,
              baseUri: cubit.mediaBaseUri,
              showMedia: visible.hints && !beside,
            ),
          if (question is! MultipleChoiceQuestion &&
              question is! BuzzerQuestion &&
              (state.game?.round.manualGrading ?? false) &&
              state.roundStatus != RoundStatus.revealed)
            Padding(
              padding: const EdgeInsets.only(top: QuizmoSpace.md),
              child: Text(
                context.tr('Der Spielleiter bewertet die Antworten.'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          if (!beside) const SizedBox(height: QuizmoSpace.xl),
          if (!beside)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (state.roundStatus == RoundStatus.revealed &&
                    toggle != null) ...[
                  toggle,
                  const SizedBox(height: 12),
                ],
                if (visible.question) ...[
                  QuestionMediaView(
                    media: question.stageMedia,
                    revealRound: state.game?.round,
                    baseUri: cubit.mediaBaseUri,
                    playback: MediaPlayback.onDevice(
                      state.game,
                      stopped: latestHintPlays(
                        state.game?.round ?? RoundState.idle,
                      ),
                    ),
                    playbackRevision: state.game?.tvMediaRevision ?? 0,
                    commandRevision: state.game?.tvMediaCommandRevision ?? 0,
                  ),
                  const SizedBox(height: 16),
                ],
                if (state.roundStatus == RoundStatus.revealed) ...[
                  const SizedBox(height: QuizmoSpace.sm),
                  if (state.game case final game?
                      when game.round.snowflake != null)
                    SnowflakeResultView(game: game, fontSize: 16)
                  else if (question case final LocationQuestion location
                      when state.game != null)
                    LocationResultView(game: state.game!, question: location)
                  else if (question case final ImagePinQuestion pin
                      when state.game != null)
                    ImagePinResultView(
                      game: state.game!,
                      question: pin,
                      baseUri: cubit.mediaBaseUri,
                    )
                  else if (question is! MultipleChoiceQuestion &&
                      question is! BuzzerQuestion)
                    _AfterDrumroll(
                      key: ValueKey('solution-${question.id}'),
                      child: RevealedSolution(
                        label: question is TrueFalseQuestion
                            ? context.tr(question.solutionLabel)
                            : solutionText(context, question),
                        fontSize: 20,
                      ),
                    ),
                  if (visible.solution)
                    QuestionMediaView(
                      media: question.solutionMedia,
                      baseUri: cubit.mediaBaseUri,
                      playback: MediaPlayback.onDevice(state.game),
                      playbackRevision: state.game?.tvMediaRevision ?? 0,
                      commandRevision: state.game?.tvMediaCommandRevision ?? 0,
                    ),
                ],
              ],
            ),
        ],
      ),
    );
    // Last on the page: what the TV tells the room (#144).
    final overview = _overview(context);
    if (state.game?.poker case final poker?) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.tr("{0} Chips · Einsatz: {1}", [
              poker.chips[state.me?.teamId] ?? 0,
              poker.wagers[state.me?.teamId] ?? 0,
            ]),
          ),
          if ((poker.chips[state.me?.teamId] ?? 0) == 0 &&
              ((poker.wagers[state.me?.teamId] ?? 0) == 0 ||
                  poker.settledTeamIds.contains(state.me?.teamId)))
            Text(
              context.tr(
                "Ausgeschieden · Du kannst weiter mitraten, erhältst aber keine Punkte oder Chips.",
              ),
              style: theme.textTheme.titleMedium?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          if (!beside)
            for (final line in jokerPlayLines(context, state.game!))
              Text(line, style: theme.textTheme.titleSmall),
          if (!state.mayAnswerPoker && state.roundStatus.acceptsInput)
            Text(
              context.tr("Dein Team setzt aus oder wurde bereits gewertet."),
            ),
          const SizedBox(height: 12),
          view,
          overview,
        ],
      );
    }
    // Jokers of standard and Jeopardy games are played while answering.
    final teamId = state.me?.teamId;
    final ownLine = state.game == null
        ? null
        : knockoutOwnLine(
            context,
            state.game!,
            state.game!.participantId(state.me),
          );
    final jokerControls =
        (state.game?.jokers == null || teamId == null) && ownLine == null
        ? null
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (ownLine != null)
                Text(
                  ownLine,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color:
                        state.game!.knockout!.isOut(
                          state.game!.participantId(state.me)!,
                        )
                        ? theme.colorScheme.error
                        : null,
                  ),
                ),
              if (state.game case final game?
                  when game.knockout != null && !beside)
                for (final line in knockoutLines(context, game))
                  Text(line, style: theme.textTheme.bodyMedium),
              if (!beside)
                for (final line in jokerPlayLines(context, state.game!))
                  Text(line, style: theme.textTheme.titleSmall),
              // The audience of the own team's joker (only this team gets it).
              if (state.game?.jokers?.audienceFor(teamId) case final audience?)
                AudienceView(audience: audience),
              if (state.roundStatus.acceptsInput &&
                  teamId != null &&
                  state.game?.jokers != null)
                JokerPlayForm(
                  game: state.game!,
                  teamId: teamId,
                  onUse: (jokerId, _, target) =>
                      cubit.useJoker(jokerId, targetTeamId: target),
                ),
            ],
          );
    if (jeopardy == null || !jeopardy.hasActiveQuestion) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          view,
          if (jokerControls != null) ...[
            const SizedBox(height: 16),
            jokerControls,
          ],
          overview,
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _PlayerJeopardyBanner(state: state, jeopardy: jeopardy),
        const SizedBox(height: 16),
        view,
        if (jokerControls != null) ...[
          const SizedBox(height: 16),
          jokerControls,
        ],
        if (state.roundStatus == RoundStatus.revealed) ...[
          const SizedBox(height: 24),
          _PlayerBoard(state: state, jeopardy: jeopardy),
        ],
        overview,
      ],
    );
  }

  /// The overview keeps the secret of the drumroll like the solution does.
  Widget _overview(BuildContext context) {
    final game = state.game;
    if (game == null || StageBeside.of(context)) return const SizedBox.shrink();
    final overview = PlayerRoundOverview(
      game: game,
      playerId: state.playerId,
      // Wide windows have the standings beside the question.
      showStandings: !formFactorOf(context).isWide,
    );
    if (!PlayerRoundOverview.isRevealed(game)) return overview;
    return _AfterDrumroll(
      key: ValueKey(
        'overview-${game.round.question?.id}-${game.round.startedAtHostMicros}',
      ),
      child: overview,
    );
  }
}

/// Tells the player that their input arrived and what happens next, so a
/// press never looks as if nothing happened. In a verbal round it also
/// explains that the answer is spoken.
class AwaitingHostCard extends StatelessWidget {
  const AwaitingHostCard({required this.state, super.key});

  final PlayerSessionState state;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final round = state.game?.round;
    if (round == null || !state.mayAnswerQuestion) {
      return const SizedBox.shrink();
    }
    final submitted = state.lastSubmittedOptionId != null;
    final sending =
        state.submissionStatus == SubmissionStatus.sending ||
        state.submissionStatus == SubmissionStatus.uncertain;
    final (IconData icon, String title, String body) = switch (submitted) {
      true when sending => (
        Icons.schedule,
        context.tr('Antwort wird gesendet…'),
        context.tr('Warte auf die Bestätigung.'),
      ),
      true => (
        Icons.check_circle,
        context.tr('Antwort eingeloggt'),
        round.voting
            ? context.tr('Stimmt jetzt für den besten fremden Beitrag.')
            : round.manualGrading
            ? context.tr('Warte auf die Bewertung durch den Spielleiter…')
            : round.status.acceptsInput
            ? context.tr('Warte, bis der Spielleiter die Frage auflöst…')
            : context.tr(
                'Antworten sind geschlossen. Warte auf die Auflösung durch den Spielleiter…',
              ),
      ),
      false when round.verbal && round.status.acceptsInput => (
        Icons.record_voice_over_outlined,
        context.tr('Mündliche Antwort'),
        context.tr(
          'Sag deine Antwort laut. Tippen ist freiwillig, der Spielleiter bewertet.',
        ),
      ),
      false => (Icons.edit_outlined, '', ''),
    };
    if (title.isEmpty) return const SizedBox.shrink();
    final colors = QuizmoColors.of(context);
    // Green once the answer is in, neutral while it is on its way.
    final (background, foreground) = switch (submitted) {
      true when sending => (scheme.surfaceContainerHigh, scheme.onSurface),
      true => (colors.successContainer, colors.onSuccessContainer),
      false => (scheme.secondaryContainer, scheme.onSecondaryContainer),
    };
    return Card(
      key: const ValueKey('awaiting-host'),
      color: background,
      margin: const EdgeInsets.only(top: QuizmoSpace.lg),
      child: HapticCue(
        // Felt when the green mark shows: the answer is in.
        cue: submitted && !sending ? VibrationCue.answerLocked : null,
        id: [
          state.playerId,
          round.question?.id,
          round.startedAtHostMicros,
          'locked',
        ].join('/'),
        child: Semantics(
          liveRegion: true,
          child: Padding(
            padding: const EdgeInsets.all(QuizmoSpace.lg),
            child: Row(
              children: [
                // The mark pops in when the state changes: the press counted.
                TweenAnimationBuilder<double>(
                  key: ValueKey(icon),
                  tween: Tween(begin: 0.6, end: 1),
                  duration: QuizmoMotion.of(context, QuizmoMotion.slow),
                  curve: Curves.easeOutBack,
                  builder: (context, scale, child) =>
                      Transform.scale(scale: scale, child: child),
                  child: Icon(icon, size: 36, color: foreground),
                ),
                const SizedBox(width: QuizmoSpace.lg),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontSize: 20,
                          color: foreground,
                        ),
                      ),
                      const SizedBox(height: QuizmoSpace.xs),
                      Text(
                        body,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: foreground,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The verdict of a revealed question for this player: right, partly right,
/// wrong or no answer, each with its own icon and colour, in the words of
/// [roundFeedback].
///
/// A reveal is a moment: the card first holds its breath for a drumroll
/// ([_drumroll], bulbs light one after the other), then the verdict lights
/// up and can be felt. With reduced motion the verdict stands at once.
class _VerdictCard extends StatefulWidget {
  const _VerdictCard({required this.game, required this.playerId, super.key});

  final GameState game;
  final String playerId;

  @override
  State<_VerdictCard> createState() => _VerdictCardState();
}

/// The beat before a verdict or a solution shows.
const _drumroll = Duration(milliseconds: 600);

class _VerdictCardState extends State<_VerdictCard>
    with SingleTickerProviderStateMixin {
  /// Runs through the drumroll and then the rise of the verdict.
  late final AnimationController _show = AnimationController(
    vsync: this,
    duration: _drumroll + QuizmoMotion.slow,
  );

  /// Share of [_show] that the drumroll takes.
  static final double _beat =
      _drumroll.inMilliseconds / (_drumroll + QuizmoMotion.slow).inMilliseconds;

  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (QuizmoMotion.reduced(context)) {
      _show.value = 1;
    } else {
      _show.forward();
    }
  }

  @override
  void dispose() {
    _show.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = QuizmoColors.of(context);
    final game = widget.game;
    final playerId = widget.playerId;
    final accuracy = roundAccuracy(game, playerId);
    final (background, foreground, icon) = switch (accuracy) {
      null => (
        scheme.surfaceContainerHigh,
        scheme.onSurface,
        Icons.remove_circle_outline,
      ),
      >= 1 => (
        colors.successContainer,
        colors.onSuccessContainer,
        Icons.check_circle,
      ),
      <= 0 => (scheme.errorContainer, scheme.onErrorContainer, Icons.cancel),
      _ => (colors.warningContainer, colors.onWarningContainer, Icons.adjust),
    };
    final verdict = Row(
      children: [
        Icon(icon, size: 32, color: foreground),
        const SizedBox(width: QuizmoSpace.md),
        Expanded(
          child: Text(
            roundFeedback(game, playerId, context: context),
            style: theme.textTheme.titleLarge?.copyWith(
              color: foreground,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
    return AnimatedBuilder(
      animation: _show,
      builder: (context, _) {
        final rolling = _show.value < _beat;
        // 0 → 1 while the verdict rises into place.
        final rise = rolling
            ? 0.0
            : QuizmoMotion.enter.transform(
                ((_show.value - _beat) / (1 - _beat)).clamp(0.0, 1.0),
              );
        return Card(
          // Keeps the verdict off the answer controls (e.g. the buzzer).
          margin: const EdgeInsets.only(bottom: QuizmoSpace.lg),
          color: rolling ? scheme.surfaceContainerHigh : background,
          child: Padding(
            padding: const EdgeInsets.all(QuizmoSpace.lg),
            child: rolling
                ? ExcludeSemantics(
                    child: SizedBox(
                      height: 32,
                      child: _DrumrollBulbs(
                        progress: _show.value / _beat,
                        lit: colors.stageGlow,
                        dim: scheme.outlineVariant,
                      ),
                    ),
                  )
                : HapticCue(
                    // Felt when the verdict lights up.
                    cue: switch (accuracy) {
                      null => null,
                      >= 1 => VibrationCue.right,
                      <= 0 => VibrationCue.wrong,
                      _ => null,
                    },
                    id: [
                      playerId,
                      game.round.question?.id,
                      game.round.startedAtHostMicros,
                      'verdict',
                    ].join('/'),
                    child: Opacity(
                      opacity: rise,
                      child: Transform.translate(
                        offset: Offset(0, 8 * (1 - rise)),
                        child: verdict,
                      ),
                    ),
                  ),
          ),
        );
      },
    );
  }
}

/// Five bulbs that light one after the other while [progress] runs to 1.
class _DrumrollBulbs extends StatelessWidget {
  const _DrumrollBulbs({
    required this.progress,
    required this.lit,
    required this.dim,
  });

  final double progress;
  final Color lit;
  final Color dim;

  static const _count = 5;

  @override
  Widget build(BuildContext context) {
    final on = (progress * (_count + 1)).floor();
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var index = 0; index < _count; index++)
          Container(
            width: 12,
            height: 12,
            margin: const EdgeInsets.symmetric(horizontal: QuizmoSpace.sm),
            decoration: BoxDecoration(
              color: index < on ? lit : dim,
              shape: BoxShape.circle,
            ),
          ),
      ],
    );
  }
}

/// Holds [child] back for the drumroll of the reveal and then fades it in;
/// it keeps its place meanwhile, so nothing jumps. No wait with reduced
/// motion.
class _AfterDrumroll extends StatelessWidget {
  const _AfterDrumroll({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (QuizmoMotion.reduced(context)) return child;
    final total = _drumroll + QuizmoMotion.base;
    final beat = _drumroll.inMilliseconds / total.inMilliseconds;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: total,
      builder: (context, value, child) => Opacity(
        opacity: value < beat ? 0 : (value - beat) / (1 - beat),
        child: child,
      ),
      child: child,
    );
  }
}

/// The board between two questions, as seen on a player's phone.
class _PlayerBoard extends StatelessWidget {
  const _PlayerBoard({required this.state, required this.jeopardy});

  final PlayerSessionState state;
  final JeopardyState jeopardy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final game = state.game!;
    final picker = game.participantName(jeopardy.currentTeamId);
    final isDailyDouble = jeopardy.pendingDailyDoubleId != null;
    final mayPick = state.isConnected && game.mayPickQuestion(state.playerId);
    // The large board next to it takes the pick; under a revealed question
    // the stage has no board.
    final boardBeside = StageBeside.of(context) && state.question == null;
    final score = game.mode is TeamMode
        ? game.teamScores[jeopardy.currentTeamId] ?? 0
        : game.scores.byPlayer[jeopardy.currentTeamId] ?? 0;
    final maxWager = score > jeopardy.board.highestRowPoints
        ? score
        : jeopardy.board.highestRowPoints;
    final cubit = context.read<PlayerSessionCubit>();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          isDailyDouble
              ? context.tr("Daily Double! {0} is placing a wager…", [
                  picker ?? context.tr('The picking team'),
                ])
              : picker == null
              ? context.tr("Waiting for the next question…")
              : context.tr("{0} picks the next question", [picker]),
          textAlign: TextAlign.center,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        // The question of a Daily Double is picked already.
        if (!isDailyDouble) ...[
          const SizedBox(height: 16),
          Text(
            jeopardy.pendingPickQuestionId != null
                ? context.tr(
                    "Fragenauswahl wartet auf Bestätigung durch den Spielleiter.",
                  )
                : !game.isStarted
                ? context.tr("Warte auf den Start durch den Spielleiter.")
                : mayPick
                ? (game.mode is TeamMode
                      ? context.tr(
                          "Dein Team ist dran! Wählt die nächste Frage.",
                        )
                      : context.tr("Du bist dran! Wähle die nächste Frage."))
                : context.tr("{0} ist dran.", [
                    game.participantName(jeopardy.currentTeamId) ??
                        context.tr("Der nächste Teilnehmer"),
                  ]),
            textAlign: TextAlign.center,
          ),
        ],
        const SizedBox(height: 16),
        if (isDailyDouble && mayPick)
          DailyDoubleWagerView(
            key: ValueKey(jeopardy.pendingDailyDoubleId),
            maxWager: maxWager,
            onWager: (wager) => cubit.placeDailyDoubleWager(
              jeopardy.pendingDailyDoubleId!,
              wager,
            ),
          ),
        if (!boardBeside)
          JeopardyBoardView(
            board: jeopardy.board,
            completedQuestionIds: game.completedQuestionIds,
            winners: game.questionWinners,
            highlightQuestionId: jeopardy.pendingDailyDoubleId,
            pendingQuestionId: jeopardy.pendingPickQuestionId,
            onSelect: mayPickOnBoard(state) ? cubit.selectJeopardyCell : null,
          ),
      ],
    );
  }
}

/// Says what a board question is worth and whether this player may answer.
class _PlayerJeopardyBanner extends StatelessWidget {
  const _PlayerJeopardyBanner({required this.state, required this.jeopardy});

  final PlayerSessionState state;
  final JeopardyState jeopardy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final game = state.game!;
    final questionId = game.round.question?.id;
    final category = questionId == null
        ? null
        : jeopardy.board.categoryNameOf(questionId);
    final picker = game.participantName(jeopardy.currentTeamId);
    final mayAnswer = game.mayAnswerQuestion(state.playerId);
    final isOpen = state.roundStatus.acceptsInput;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            if (category != null) Chip(label: Text(category)),
            Chip(
              avatar: jeopardy.activeIsDailyDouble
                  ? const Icon(Icons.star, size: 16)
                  : null,
              label: Text(
                context.tr("{0} pts{1}", [
                  jeopardy.activePoints,
                  jeopardy.activeIsDailyDouble ? ' · Daily Double' : '',
                ]),
              ),
            ),
          ],
        ),
        if (isOpen && picker != null) ...[
          const SizedBox(height: 8),
          Text(
            game.round.buzzerOpenForAll
                ? context.tr(
                    game.round.question is BuzzerQuestion
                        ? "Alle dürfen buzzern"
                        : "Alle dürfen antworten",
                  )
                : mayAnswer
                ? (jeopardy.isStealRound
                      ? context.tr("Steal! Your team may answer now.")
                      : context.tr("Your team answers."))
                : (jeopardy.isStealRound
                      ? context.tr("Steal round: only the other teams answer.")
                      : jeopardy.canSteal
                      ? context.tr("{0} answers first.", [picker])
                      : context.tr("{0} answers", [picker])),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: mayAnswer ? scheme.primary : scheme.outline,
            ),
          ),
        ],
      ],
    );
  }
}

class PokerWagerView extends StatefulWidget {
  const PokerWagerView({required this.state, required this.onWager, super.key});
  final PlayerSessionState state;
  final ValueChanged<int> onWager;
  @override
  State<PokerWagerView> createState() => _PokerWagerViewState();
}

class _PokerWagerViewState extends State<PokerWagerView> {
  late final _controller = TextEditingController(
    text: '${_defaultWager(widget.state)}',
  );

  int _defaultWager(PlayerSessionState state) {
    final game = state.game!;
    final poker = game.poker!;
    final team = state.me?.teamId;
    final available = poker.availableFor(team);
    return (poker.wagers[team] ??
            (poker.startingChips ~/
                (game.totalQuestionCount > 0 ? game.totalQuestionCount : 1)))
        .clamp(
          poker.lowestStakeFor(available),
          poker.highestStakeFor(available),
        );
  }

  @override
  void didUpdateWidget(PokerWagerView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final team = widget.state.me?.teamId;
    final oldPoker = oldWidget.state.game?.poker;
    final poker = widget.state.game?.poker;
    if (oldPoker?.chips[team] != poker?.chips[team] ||
        oldPoker?.wagers[team] != poker?.wagers[team] ||
        oldPoker?.startingChips != poker?.startingChips ||
        oldPoker?.minStake != poker?.minStake ||
        oldPoker?.maxStake != poker?.maxStake ||
        oldWidget.state.game?.totalQuestionCount !=
            widget.state.game?.totalQuestionCount ||
        oldWidget.state.me?.teamId != team) {
      _controller.text = '${_defaultWager(widget.state)}';
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final poker = state.game!.poker!;
    final team = state.me?.teamId;
    final chips = poker.availableFor(team);
    final lowest = poker.lowestStakeFor(chips);
    final highest = poker.highestStakeFor(chips);
    final wager = poker.wagers[team];
    final value = int.tryParse(_controller.text);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(context.tr("Pokerchips · {0} Chips verfügbar", [chips])),
        const SizedBox(height: 16),
        if (team == null)
          Text(context.tr("Der Quizmaster muss dich einem Team zuweisen."))
        else if (state.game!.jokers?.playAimedAt(team) case final attack?)
          Text(
            context.tr(
              "Euer Team wurde von {0} angegriffen: Zwangseinsatz {1} Chips. Der Einsatz kann nicht mehr geändert werden.",
              [
                state.game!.teams[attack.teamId]?.name ?? attack.teamId,
                wager ?? 0,
              ],
            ),
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(color: Theme.of(context).colorScheme.error),
          )
        else if (chips == 0)
          Text(
            context.tr(
              "Ausgeschieden · Du kannst weiter mitraten, erhältst aber keine Punkte oder Chips.",
            ),
          )
        else ...[
          TextField(
            controller: _controller,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: lowest == 0 && highest == chips
                  ? context.tr("Einsatz (0–{0})", [chips])
                  : context.tr("Einsatz ({0}–{1})", [lowest, highest]),
              helperText: context.tr(
                lowest == 0
                    ? "Richtig: doppelte Auszahlung. Falsch: Einsatz verloren. 0 = aussetzen."
                    : "Richtig: doppelte Auszahlung. Falsch: Einsatz verloren. Aussetzen ist nicht möglich: Ohne Einsatz gilt der Mindesteinsatz.",
              ),
              helperMaxLines: 4,
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: value != null && poker.allowsStake(value, chips)
                ? () => widget.onWager(value)
                : null,
            child: Text(
              context.tr(
                wager == null ? "Teameinsatz bestätigen" : "Teameinsatz ändern",
              ),
            ),
          ),
          TextButton(
            onPressed: () => widget.onWager(highest),
            child: Text(
              highest == chips ? 'All-in' : context.tr("Höchsteinsatz"),
            ),
          ),
        ],
        if (wager != null &&
            (team == null || state.game!.jokers?.playAimedAt(team) == null))
          Text(
            context.tr(
              "Aktueller Einsatz: {0} Chips. Bis zur Schließung durch den Spielleiter beliebig änderbar.",
              [wager],
            ),
          ),
        if (state.game!.jokers != null && team != null) ...[
          const SizedBox(height: 16),
          for (final line in jokerPlayLines(context, state.game!))
            Text(line, style: Theme.of(context).textTheme.titleSmall),
          JokerPlayForm(
            game: state.game!,
            teamId: team,
            onUse: (jokerId, _, target) => context
                .read<PlayerSessionCubit>()
                .useJoker(jokerId, targetTeamId: target),
          ),
        ],
        // Unknown while the teams bet on its category.
        if (state.question case final question?) ...[
          const SizedBox(height: 16),
          QuizMarkdown(
            question.prompt,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          QuestionResultView(
            question: question,
            game: state.game!,
            highlightPlayerId: state.playerId,
          ),
          if (question.stageMedia.isNotEmpty)
            QuestionMediaView(
              media: question.stageMedia,
              revealRound: state.game?.round,
              baseUri: context.read<PlayerSessionCubit>().mediaBaseUri,
              playback: MediaPlayback.stopped,
            ),
        ],
      ],
    );
  }
}

class DailyDoubleWagerView extends StatefulWidget {
  const DailyDoubleWagerView({
    required this.maxWager,
    required this.onWager,
    super.key,
  });
  final int maxWager;
  final ValueChanged<int> onWager;
  @override
  State<DailyDoubleWagerView> createState() => _DailyDoubleWagerViewState();
}

class _DailyDoubleWagerViewState extends State<DailyDoubleWagerView> {
  late final controller = TextEditingController(text: '${widget.maxWager}');
  bool _sent = false;
  @override
  void didUpdateWidget(DailyDoubleWagerView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.maxWager != widget.maxWager) {
      controller.text = '${widget.maxWager}';
    }
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final wager = int.tryParse(controller.text.trim());
    return Padding(
      padding: const EdgeInsets.only(bottom: QuizmoSpace.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: controller,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: context.tr("Daily Double: Einsatz (1–{0})", [
                widget.maxWager,
              ]),
              helperText: context.tr(
                "Bei einer falschen Antwort verliert dein Team den Einsatz.",
              ),
              helperMaxLines: 3,
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 16),
          AnswerSubmitButton(
            sent: _sent,
            onPressed: wager != null && wager >= 1 && wager <= widget.maxWager
                ? () {
                    setState(() => _sent = true);
                    widget.onWager(wager);
                  }
                : null,
            label: context.tr("Einsatz bestätigen & Frage öffnen"),
          ),
          if (_sent)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                context.tr('Einsatz gesendet. Warte auf den Spielleiter…'),
                textAlign: TextAlign.center,
              ),
            ),
        ],
      ),
    );
  }
}

/// Asks the player to confirm the device for the host's technical check.
///
/// Bound to `Listener.onPointerDown` like the buzzer, so the tap also proves
/// that touch input reaches the app without delay.
class DeviceCheckBanner extends StatelessWidget {
  /// Creates the banner.
  const DeviceCheckBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(QuizmoSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              context.tr(
                'Technikcheck: Tippe auf den Knopf, damit die Spielleitung sieht, dass dein Gerät funktioniert.',
              ),
              style: TextStyle(color: scheme.onTertiaryContainer),
            ),
            const SizedBox(height: QuizmoSpace.sm),
            Listener(
              key: const ValueKey('device-check-tap'),
              onPointerDown: (_) {
                context.read<PlayerSessionCubit>().confirmDeviceCheck();
                // The tap also unlocks and tests the vibration (#84).
                final messenger = ScaffoldMessenger.maybeOf(context);
                final tr = context.tr;
                unawaited(
                  VibrationSettings.instance.signal().then((result) {
                    if (vibrationProblem(result) case final problem?) {
                      messenger?.showSnackBar(
                        SnackBar(content: Text(tr(problem))),
                      );
                    }
                  }),
                );
              },
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: () {},
                icon: const Icon(Icons.touch_app),
                label: Text(context.tr('Hier tippen')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The gallery entry of this device's team (or player), found by the own
/// answer, so that nobody votes for it (#101).
String? _ownGalleryEntry(PlayerSessionState state) {
  final own = state.answers?.valid ?? state.answers?.own;
  if (own is! CreativeAnswer) return null;
  for (final entry in state.game?.round.gallery ?? const <GalleryEntry>[]) {
    if (entry.assetId == own.assetId &&
        (own.assetId != null || entry.text == own.text)) {
      return entry.id;
    }
  }
  return null;
}
