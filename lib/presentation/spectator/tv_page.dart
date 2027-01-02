/// The spectator ("TV") screen.
///
/// A read-only, lean-back view of the running session for a big display: a
/// smart TV browser, a streaming stick or a casted browser tab. It subscribes
/// to the host as a `WatchRequest` spectator, so it never appears in the player
/// roster and can never influence a round, and it only ever sees the redacted
/// snapshot — the quizmaster keeps every confidential control on the host.
///
/// ## Layout
///
/// The screen is composed on a fixed 1920×1080 canvas that is scaled to fit
/// the display (letterboxed). That keeps type sizes, spacing and the amount of
/// content identical on a 1080p TV, a 4K panel and a small preview window, and
/// guarantees readability from the sofa: no text on the canvas is below 22 px,
/// which is ~2 cm on a 55" TV.
///
/// ## Shortcuts
///
/// * `T` toggles between dark (default) and light colours,
/// * `R` reconnects immediately,
/// * `Esc` closes the preview when it was opened from the host dashboard.
library;

import '../common/duel_panel.dart';
import '../common/buzzer_hold.dart';
import '../common/game_sounds.dart';
import '../common/player_avatar.dart';
import '../common/app_look.dart';
import '../common/lobby_totals_view.dart';
import '../common/media_preload_view.dart';
import '../common/scoreboard_view.dart' show stakeLabel;
import '../common/media_timeline.dart';
import '../common/media_volume.dart';
import '../common/reveal_media.dart';
import '../common/hint_views.dart';
import '../common/info_slide_view.dart';
import '../common/joker_texts.dart';
import '../common/host_clock.dart';
import '../common/knockout_texts.dart';
import '../common/circus.dart';
import '../common/creative_gallery.dart';
import '../common/pin_picture.dart';
import 'tv_category_stage.dart';
import 'tv_social.dart';
import 'tv_prompt.dart';
import '../common/question_media_view.dart';
import '../common/quizmo_logo.dart';
import '../common/quizmo_theme.dart';
import '../common/quiz_design_theme.dart';
import '../memes/meme_server_access.dart';
import '../memes/meme_tv_stage.dart';
import '../common/question_result_view.dart';

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../common/sound_output.dart';
import '../common/stage_beside.dart';
import '../common/warmup_view.dart';
import '../l10n/app_localizations.dart';
import '../room_code/room_code_card.dart' show roomCodeOf;
import '../settings/settings_page.dart';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../backend/server_launcher.dart' show defaultServerPort;
import '../../core/crypto/session_code.dart';
import '../../core/models/models.dart';
import '../../core/sync/clock.dart';
import '../../core/net/session_uri.dart';
import '../common/jeopardy_board_view.dart';
import 'spectator_session_cubit.dart';
import 'tv_code_panel.dart';
import 'tv_launch.dart';
import 'tv_final_stage.dart';
import 'tv_standings.dart';
import 'animated_score_value.dart';
import '../common/answer_countdown.dart';
import '../common/elimination_label.dart';
import '../common/media_playback.dart';
import '../common/tv_instruction.dart';
import '../common/quiz_markdown.dart';
import '../common/location_map.dart';

/// Width of the logical design canvas.
const double kTvCanvasWidth = 1920;

/// Height of the logical design canvas.
const double kTvCanvasHeight = 1080;

/// Spectator screen for large displays.
class TvPage extends StatelessWidget {
  /// Creates the TV screen.
  ///
  /// [hostUri] overrides the host address; by default it is the origin that
  /// served the page (the normal case on a TV), `?host=` or the default port
  /// on this device. [joinUri] is the address players are told to open and
  /// defaults to [hostUri]; the dashboard preview passes the LAN address here
  /// because its own connection goes through loopback.
  const TvPage({
    this.hostUri,
    this.joinUri,
    this.brightness,
    this.launchUri,
    this.clientFactory,
    this.volumeStore,
    this.soundOutput,
    super.key,
  });

  /// Replaces the sound of the device (tests have no audio plugin).
  @visibleForTesting
  final SoundOutput? soundOutput;

  /// Replaces the storage of the TV volume (tests).
  @visibleForTesting
  final MediaVolumeStore? volumeStore;

  /// Replaces the network client; widget tests inject a fake host here.
  @visibleForTesting
  final QuizClientFactory? clientFactory;

  /// Original browser URL, captured before Flutter updates its routes.
  final Uri? launchUri;

  /// Address of the host to watch.
  final Uri? hostUri;

  /// Address printed on the lobby screen for players.
  final Uri? joinUri;

  /// Initial colour scheme; `?theme=light|dark` is used when `null`.
  final Brightness? brightness;

  @override
  Widget build(BuildContext context) {
    final host = hostUri ?? _defaultHostUri(launchUri ?? Uri.base);
    return BlocProvider<SpectatorSessionCubit>(
      create: (_) {
        final factory = clientFactory;
        final cubit = factory == null
            ? SpectatorSessionCubit(baseUri: host)
            : SpectatorSessionCubit(baseUri: host, clientFactory: factory);
        unawaited(cubit.start());
        return cubit;
      },
      child: _TvView(
        volumeStore: volumeStore,
        soundOutput: soundOutput,
        joinUri: joinUri ?? host,
        initialBrightness: brightness ?? tvBrightnessFor(launchUri ?? Uri.base),
      ),
    );
  }

  /// Guesses the host: `?host=` wins, then the origin that served this page.
  static Uri _defaultHostUri(Uri launch) {
    final fromQuery = launch.queryParameters['host'];
    if (fromQuery != null && fromQuery.isNotEmpty) {
      return Uri.parse(
        fromQuery.contains('://') ? fromQuery : 'http://$fromQuery',
      );
    }
    if (kIsWeb) {
      return sessionUri(launch);
    }
    return Uri.parse('http://127.0.0.1:$defaultServerPort');
  }
}

class _TvView extends StatefulWidget {
  const _TvView({
    required this.joinUri,
    required this.initialBrightness,
    this.volumeStore,
    this.soundOutput,
  });

  final MediaVolumeStore? volumeStore;
  final SoundOutput? soundOutput;
  final Uri? joinUri;
  final Brightness? initialBrightness;

  @override
  State<_TvView> createState() => _TvViewState();
}

class _TvViewState extends State<_TvView> {
  /// This screen's own brightness (address or key T); `null` follows the
  /// host.
  late Brightness? _ownBrightness = widget.initialBrightness;
  Brightness _brightness = Brightness.dark;

  /// Whether this runs as an app on a handheld, where the screen is rotated
  /// and the system bars are hidden while the TV view is open.
  bool get _isHandheldApp =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  /// The TV's own volume for every medium, kept between visits.
  late final _volume = MediaVolume(
    store: widget.volumeStore ?? MediaVolumeStore(),
  );

  late final SoundOutput _sound = widget.soundOutput ?? openSoundOutput();

  @override
  void initState() {
    super.initState();
    unawaited(_volume.load());
    if (_isHandheldApp) {
      // The canvas is 16:9, so a phone in portrait would show a tiny strip.
      unawaited(
        SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]),
      );
      unawaited(
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
      );
    }
  }

  @override
  void dispose() {
    _volume.dispose();
    unawaited(_sound.dispose());
    if (_isHandheldApp) {
      unawaited(SystemChrome.setPreferredOrientations(const []));
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.keyT) {
      setState(() {
        _ownBrightness = _brightness == Brightness.dark
            ? Brightness.light
            : Brightness.dark;
      });
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyR) {
      unawaited(context.read<SpectatorSessionCubit>().reconnect());
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      Navigator.of(context).maybePop();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) =>
      BlocSelector<
        SpectatorSessionCubit,
        SpectatorSessionState,
        (QuizDesign, bool, ColorVision)
      >(
        selector: (state) => (
          state.game?.design ?? QuizDesign.none,
          state.game?.tvLight ?? false,
          state.game?.tvColorVision ?? ColorVision.off,
        ),
        builder: (context, look) =>
            _themed(context, look.$1, light: look.$2, vision: look.$3),
      );

  Widget _themed(
    BuildContext context,
    QuizDesign design, {
    required bool light,
    required ColorVision vision,
  }) {
    _brightness =
        _ownBrightness ?? (light ? Brightness.light : Brightness.dark);
    // The quiz design (#97) colours the whole screen, also outside the
    // canvas.
    final theme = designedTheme(design, _brightness, vision: vision);
    final scheme = theme.colorScheme;

    return AppLook(
      style: LookStyle.circus,
      brightness: _brightness,
      vision: vision,
      child: Theme(
        data: theme,
        child: Scaffold(
          backgroundColor: scheme.surface,
          body: Focus(
            autofocus: true,
            onKeyEvent: _onKey,
            child: Stack(
              // The Scaffold body is laid out with loose constraints, so a
              // Stack sizes itself to its non-positioned children. Once the
              // join code field below collapses to `SizedBox.shrink` (connected)
              // that would be 0×0 and nothing of the TV screen would be painted.
              fit: StackFit.expand,
              children: [
                // The light behind the stage.
                const Positioned.fill(
                  child: QuizmoBackdrop(child: SizedBox.expand()),
                ),
                Positioned.fill(
                  child: MediaQuery(
                    // Device text scaling would break the fixed canvas.
                    data: MediaQuery.of(context)
                        .copyWith(textScaler: TextScaler.noScaling),
                    child: FittedBox(
                      fit: BoxFit.contain,
                      child: SizedBox(
                        width: kTvCanvasWidth,
                        height: kTvCanvasHeight,
                        child:
                            BlocBuilder<
                              SpectatorSessionCubit,
                              SpectatorSessionState
                            >(
                              builder: (context, state) => SessionMediaAccess(
                                baseUri: state.mediaBaseUri,
                                preloader: context
                                    .read<SpectatorSessionCubit>()
                                    .preloader,
                                child: MediaVolumeScope(
                                  volume: _volume,
                                  child: MediaBlockReporter(
                                    onChanged: context
                                        .read<SpectatorSessionCubit>()
                                        .mediaBlocked,
                                    child: GameSounds(
                                      game: state.game,
                                      connected: state.isConnected,
                                      hostNowMicros: () =>
                                          state.hostNowMicros(steadyNow()),
                                      output: _sound,
                                      child: TvMemePictures(
                                        streamed:
                                            state.game?.meme?.streamed ?? false,
                                        grants: context
                                            .read<SpectatorSessionCubit>()
                                            .blockGrants,
                                        host: state.mediaBaseUri,
                                        credential: () => context
                                            .read<SpectatorSessionCubit>()
                                            .memeCredential,
                                        child: TvScreen(
                                          state: state,
                                          joinUri: widget.joinUri,
                                          reactions: context
                                              .read<SpectatorSessionCubit>()
                                              .reactions,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                      ),
                    ),
                  ),
                ),
                const Positioned(
                  top: 12,
                  left: 12,
                  child: SafeArea(child: SettingsButton(hostSettings: false)),
                ),
                // Browsers stay silent until somebody touches the page; a TV
                // nobody touches would never tell why.
                Positioned(
                  top: 12,
                  left: 68,
                  child: SafeArea(
                    child:
                        BlocSelector<
                          SpectatorSessionCubit,
                          SpectatorSessionState,
                          bool
                        >(
                          selector: (state) => state.game?.tvSounds ?? false,
                          builder: (context, wanted) => wanted
                              ? SoundLockedHint(output: _sound)
                              : const SizedBox.shrink(),
                        ),
                  ),
                ),
                // An encrypted room (#228): the TV shows its own code.
                BlocSelector<
                  SpectatorSessionCubit,
                  SpectatorSessionState,
                  bool
                >(
                  selector: (state) =>
                      state.needsRoomCode && !state.isConnected,
                  builder: (context, needed) => needed
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(QuizmoSpace.xl),
                            child: TvCodePanel(
                              room: context
                                  .read<SpectatorSessionCubit>()
                                  .baseUri,
                              onKey: () => unawaited(
                                context
                                    .read<SpectatorSessionCubit>()
                                    .reconnect(),
                              ),
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
                BlocBuilder<SpectatorSessionCubit, SpectatorSessionState>(
                  // Only when the host asked for a code, not for every short
                  // interruption.
                  builder: (context, state) =>
                      state.isConnected || !state.needsJoinCode
                      ? const SizedBox.shrink()
                      : Align(
                          alignment: Alignment.bottomCenter,
                          child: SafeArea(
                            child: SizedBox(
                              width: 420,
                              child: Padding(
                                padding: const EdgeInsets.all(16),
                                child: TextField(
                                  obscureText: true,
                                  enableSuggestions: false,
                                  autocorrect: false,
                                  maxLength: 64,
                                  decoration: InputDecoration(
                                    labelText: context.tr('Join code'),
                                    helperText: context.tr(
                                      'Enter the code and press Enter to reconnect.',
                                    ),
                                  ),
                                  onSubmitted: (code) => context
                                      .read<SpectatorSessionCubit>()
                                      .setJoinCode(code),
                                ),
                              ),
                            ),
                          ),
                        ),
                ),
                if (Navigator.of(context).canPop())
                  // SafeArea keeps the button clear of the status bar and
                  // display cutouts, where it could not be tapped.
                  Positioned.fill(
                    child: SafeArea(
                      child: Align(
                        alignment: Alignment.topRight,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: IconButton.filledTonal(
                            tooltip: context.tr("Close TV view"),
                            iconSize: 28,
                            icon: const Icon(Icons.close),
                            onPressed: () => Navigator.of(context).maybePop(),
                          ),
                        ),
                      ),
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

// ------------------------------------------------------------------- stage ---

/// The 1920×1080 design canvas of the TV screen for a given [state].
///
/// Pure function of its inputs (no networking), which keeps it testable.
class TvScreen extends StatelessWidget {
  /// Creates the canvas content.
  const TvScreen({
    required this.state,
    this.joinUri,
    this.reactions,
    super.key,
  });

  /// Live reactions of the players (#106).
  final Stream<List<Reaction>>? reactions;

  final SpectatorSessionState state;

  /// Address players are told; `null` before the server runs (preview).
  final Uri? joinUri;

  @override
  Widget build(BuildContext context) => QuizDesignTheme.of(
    state.game,
    child: Builder(
      builder: (context) => HostClock(
        nowMicros: _hostNow,
        child: AvatarScope(
          players: state.game?.players ?? const {},
          bytesOf: AvatarScope.bytesOfContext(context),
          child: _stack(context, Theme.of(context).colorScheme),
        ),
      ),
    ),
  );

  int _hostNow() => state.hostNowMicros(steadyNow());

  Widget _stack(BuildContext context, ColorScheme scheme) {
    return Stack(
      children: [
        // Jumps of the host in a medium; still pictures never follow.
        MediaSeekCommand(
          seek: state.game?.tvMediaSeek,
          child: _content(context),
        ),
        Positioned.fill(child: _FirstBuzzFlash(round: state.game?.round)),
        if (state.game case final game? when game.chatOnTv)
          Positioned(
            left: 32,
            bottom: 32,
            child: TvChatCorner(game: game, entries: state.chat),
          ),
        if (reactions case final stream?)
          Positioned.fill(child: ReactionOverlay(reactions: stream)),
        if (state.deviceCheckActive)
          Positioned(
            left: 0,
            right: 0,
            bottom: 24,
            child: Center(
              child: Container(
                key: const ValueKey('tv-device-check'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 40,
                  vertical: 20,
                ),
                decoration: BoxDecoration(
                  color: QuizmoColors.of(context).successContainer,
                  borderRadius: BorderRadius.circular(QuizmoRadius.xl),
                  border: Border.all(color: QuizmoColors.of(context).success),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.check_circle,
                      size: 44,
                      color: QuizmoColors.of(context).success,
                    ),
                    const SizedBox(width: 16),
                    Text(
                      context.tr('Technikcheck: Dieser TV ist verbunden.'),
                      style: TextStyle(
                        fontSize: 34,
                        fontWeight: FontWeight.w700,
                        color: QuizmoColors.of(context).onSuccessContainer,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _content(BuildContext context) {
    final game = state.game;
    final full = game == null ? null : _fullStage(game, state);
    return Padding(
      padding: const EdgeInsets.fromLTRB(64, 40, 64, 48),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Header(state: state),
          const SizedBox(height: 32),
          Expanded(
            child: game == null
                ? _ConnectingStage(state: state, joinUri: joinUri ?? Uri())
                : full ??
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: _MainStage(
                              game: game,
                              state: state,
                              joinUri: joinUri,
                            ),
                          ),
                          const SizedBox(width: 40),
                          SizedBox(
                            width: 620,
                            child: switch (state.guestWifi) {
                              // The Jeopardy board replaces the lobby, so the
                              // join codes take the (still empty) standings slot.
                              final wifi
                                  when _JoinColumn.isJeopardyOpening(game) =>
                                _JoinColumn(
                                  wifi: wifi,
                                  joinUri: joinUri,
                                  game: game,
                                ),
                              final wifi? when !_LobbyStage.isPregame(game) =>
                                Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(
                                      child: _StandingsPanel(
                                        game: game,
                                        maxEntries: 6,
                                      ),
                                    ),
                                    const SizedBox(height: 24),
                                    _WifiCorner(wifi: wifi),
                                  ],
                                ),
                              _ => _StandingsPanel(game: game),
                            },
                          ),
                        ],
                      ),
          ),
        ],
      ),
    );
  }
}

/// The stage of the TV alone, without its header and standings: for a player
/// who has it on the own screen, in the look of that page. Host clock, avatars
/// and reactions come from there.
class TvStageView extends StatelessWidget {
  /// Creates the stage for [state], which has a game.
  const TvStageView({required this.state, this.onPickQuestion, super.key});

  final SpectatorSessionState state;

  /// Picks a field of the Jeopardy board; `null`: the board only shows.
  final ValueChanged<String>? onPickQuestion;

  /// The smallest canvas for what [game] shows now: the room it has on the
  /// 1920×1080 of [TvScreen]. A larger one of any shape is fine.
  static Size canvasFor(GameState game) => switch (game) {
    // Two halves beside each other.
    GameState(warmup: _?) => const Size(1400, 760),
    GameState(isFinished: true, protocol: _?) => const Size(1500, 888),
    _ => const Size(1132, 888),
  };

  @override
  Widget build(BuildContext context) {
    final game = state.game!;
    return Stack(
      children: [
        MediaSeekCommand(
          seek: game.tvMediaSeek,
          child:
              _fullStage(game, state) ??
              _MainStage(
                game: game,
                state: state,
                joinUri: null,
                onPickQuestion: onPickQuestion,
              ),
        ),
        Positioned.fill(child: _FirstBuzzFlash(round: game.round)),
      ],
    );
  }
}

/// What takes the whole stage, standings included: the reaction game and the
/// end of the quiz. `null` for everything else.
Widget? _fullStage(GameState game, SpectatorSessionState state) {
  if (game.warmup != null) return WarmupTvStage(game: game);
  final protocol = game.protocol;
  if (!game.isFinished || protocol == null) return null;
  return TvFinalStage(
    protocol: protocol,
    review: game.showFinalReview
        ? _TvPanel(
            child: _FinalReviewStage(
              key: ValueKey(game.roundHistory.first.startedAtHostMicros),
              game: game,
              state: state,
            ),
          )
        : null,
  );
}

class _Header extends StatelessWidget {
  const _Header({required this.state});

  final SpectatorSessionState state;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final mode = state.game == null ? null : context.tr(state.game!.mode.label);

    return SizedBox(
      height: 72,
      child: Row(
        children: [
          // The quiz's own logo (#97) replaces the Quizmo logo in the corner
          // for the whole game, the winner page included.
          if (state.game?.design.logo != null)
            DesignLogo(
              design: state.game!.design,
              height: 64,
              baseUri: state.mediaBaseUri,
            )
          else
            const QuizmoLogo(size: 64),
          const SizedBox(width: 20),
          Text(
            'Quizmo',
            style: theme.textTheme.displaySmall?.copyWith(fontSize: 44),
          ),
          if (state.serverName case final name?) ...[
            const SizedBox(width: 20),
            Text(
              name,
              style: theme.textTheme.bodyLarge?.copyWith(
                fontSize: 28,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
          const Spacer(),
          if (state.game?.recoveryPaused == true) ...[
            _Pill(
              label: context.tr('Recovery paused'),
              color: QuizmoColors.of(context).warningContainer,
              foreground: QuizmoColors.of(context).onWarningContainer,
              dotColor: QuizmoColors.of(context).warning,
            ),
            const SizedBox(width: 16),
          ],
          if (mode != null) ...[
            _Pill.quiet(label: mode),
            const SizedBox(width: 16),
          ],
          _ConnectionPill(state: state),
          // Leave room for the close button of the dashboard preview.
          const SizedBox(width: 24),
        ],
      ),
    );
  }
}

class _ConnectionPill extends StatelessWidget {
  const _ConnectionPill({required this.state});

  final SpectatorSessionState state;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = QuizmoColors.of(context);
    final (label, dot) = state.isConnected
        ? (context.tr("LIVE"), colors.success)
        : (
            state.reconnectAttempt == 0
                ? context.tr("CONNECTING")
                : context.tr("RECONNECTING"),
            colors.warning,
          );
    return _Pill(
      label: label,
      color: scheme.surfaceContainerHigh,
      dotColor: dot,
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({
    required this.label,
    required this.color,
    this.foreground,
    this.dotColor,
  });

  /// A pill that only labels something (category, kind of question).
  const _Pill.quiet({required this.label})
    : color = null,
      foreground = null,
      dotColor = null;

  final String label;

  /// Fill; the quiet pill takes a step of the surface ladder.
  final Color? color;

  /// Text colour: the `on*` partner of [color].
  final Color? foreground;
  final Color? dotColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: QuizmoSpace.xl,
        vertical: QuizmoSpace.md,
      ),
      decoration: BoxDecoration(
        color: color ?? scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(QuizmoRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dotColor != null) ...[
            Container(
              width: 16,
              height: 16,
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: QuizmoSpace.md),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(
                fontSize: 24,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
                height: 1.2,
                color:
                    foreground ??
                    (color == null
                        ? scheme.onSurfaceVariant
                        : scheme.onSurface),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Rounded surface that frames one area of the canvas.
class _TvPanel extends StatelessWidget {
  const _TvPanel({
    required this.child,
    this.padding = QuizmoSpace.xxxl,
    this.awning = false,
    this.sunburst = false,
  });

  final Widget child;
  final double padding;

  /// The striped awning across the top: the lobby opens the show.
  final bool awning;

  /// The rays of the big top behind an announcement (category, slide).
  final bool sunburst;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget content = Padding(padding: EdgeInsets.all(padding), child: child);
    if (sunburst) content = QuizmoBackdrop(child: content);
    if (awning) {
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const AwningBand(height: 44, stripe: 48),
          Expanded(child: content),
        ],
      );
    }
    return Container(
      clipBehavior: awning || sunburst ? Clip.antiAlias : Clip.none,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(QuizmoRadius.xl),
        border: Border.all(color: scheme.outlineVariant, width: 1.5),
      ),
      child: content,
    );
  }
}

/// One gentle fade of gold across the stage when the first buzz arrives.
/// A single fade, never a strobe, and nothing at all with "reduce motion".
class _FirstBuzzFlash extends StatefulWidget {
  const _FirstBuzzFlash({required this.round});

  final RoundState? round;

  @override
  State<_FirstBuzzFlash> createState() => _FirstBuzzFlashState();
}

class _FirstBuzzFlashState extends State<_FirstBuzzFlash>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
    value: 1,
  );

  @override
  void didUpdateWidget(_FirstBuzzFlash oldWidget) {
    super.didUpdateWidget(oldWidget);
    final before = oldWidget.round;
    final now = widget.round;
    if (before == null || now == null) return;
    if (before.question?.id == now.question?.id &&
        before.startedAtHostMicros == now.startedAtHostMicros &&
        before.buzzerQueue.isEmpty &&
        now.buzzerQueue.isNotEmpty &&
        !QuizmoMotion.reduced(context)) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final glow = QuizmoColors.of(context).stageGlow;
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) => _controller.isAnimating
            ? ColoredBox(
                key: const ValueKey('tv-first-buzz-flash'),
                color: glow.withValues(
                  alpha:
                      0.22 *
                      (1 - QuizmoMotion.enter.transform(_controller.value)),
                ),
              )
            : const SizedBox.shrink(),
      ),
    );
  }
}

// ----------------------------------------------------------- connecting ---

class _ConnectingStage extends StatelessWidget {
  const _ConnectingStage({required this.state, required this.joinUri});

  final SpectatorSessionState state;
  final Uri joinUri;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final hasFailed = state.reconnectAttempt > 0 || state.error != null;

    return _TvPanel(
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 96,
              height: 96,
              child: CircularProgressIndicator(
                strokeWidth: 8,
                color: hasFailed
                    ? QuizmoColors.of(context).warning
                    : scheme.primary,
              ),
            ),
            const SizedBox(height: 40),
            Text(
              hasFailed
                  ? context.tr("Host not reachable — retrying…")
                  : context.tr("Connecting to the quiz…"),
              style: theme.textTheme.headlineLarge?.copyWith(
                fontSize: 56,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              joinUri.authority,
              style: theme.textTheme.headlineMedium?.copyWith(
                fontSize: 40,
                color: scheme.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (hasFailed) ...[
              const SizedBox(height: 20),
              Text(
                context.tr(
                  "Make sure the TV and the quizmaster are on the same network and the host server is running.",
                ),
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontSize: 28,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------ main stage ---

class _MainStage extends StatelessWidget {
  const _MainStage({
    required this.game,
    required this.state,
    required this.joinUri,
    this.onPickQuestion,
  });

  final GameState game;
  final SpectatorSessionState state;
  final Uri? joinUri;

  /// See [TvStageView.onPickQuestion]; a TV takes no input.
  final ValueChanged<String>? onPickQuestion;

  @override
  Widget build(BuildContext context) {
    final question = game.round.question;
    final jeopardy = game.jeopardy;
    // A Meme-Party shows its rounds instead of questions (#116); the lobby
    // keeps its join codes.
    if (game.meme case final meme? when meme.phase != MemePhase.lobby) {
      return _TvPanel(child: TvMemeStage(game: game));
    }
    if (game.showFinalReview) {
      return _TvPanel(
        child: _FinalReviewStage(
          key: ValueKey(game.roundHistory.first.startedAtHostMicros),
          game: game,
          state: state,
        ),
      );
    }
    if (game.resultsHidden &&
        game.completedQuestionIds.contains(question?.id)) {
      return _TvPanel(
        child: Center(
          child: Text(
            context.tr('Frage abgeschlossen. Die Auflösung folgt am Quizende.'),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 44),
          ),
        ),
      );
    }
    // Announcements (a slide, the next category) stand in the rays of the
    // big top; the lobby opens under the awning.
    final announces = game.showsSlide || (game.poker?.questionHidden ?? false);
    return _TvPanel(
      sunburst: announces,
      awning: !announces && question == null && jeopardy == null,
      child: AnimatedSwitcher(
        duration: QuizmoMotion.of(context, const Duration(milliseconds: 350)),
        child: switch ((question, jeopardy)) {
          _ when game.showsSlide => InfoSlideView(
            key: ValueKey('slide-${game.activeSlide!.id}'),
            slide: game.activeSlide!,
            large: true,
            playback: MediaPlayback.onTv(game),
            playbackRevision: game.tvMediaRevision,
            commandRevision: game.tvMediaCommandRevision,
          ),
          _ when game.poker?.questionHidden ?? false => TvCategoryStage(
            key: ValueKey('category-${game.round.startedAtHostMicros}'),
            game: game,
          ),
          (final Question current, _) => _QuestionStage(
            key: ValueKey(current.id),
            game: game,
            question: current,
            state: state,
          ),
          (null, final JeopardyState board)
              when board.pendingDailyDoubleId != null =>
            _DailyDoubleStage(
              key: ValueKey('daily-${board.pendingDailyDoubleId}'),
              game: game,
              jeopardy: board,
            ),
          (null, final JeopardyState board) => _JeopardyBoardStage(
            key: const ValueKey('board'),
            game: game,
            jeopardy: board,
            joinUri: joinUri,
            onPick: onPickQuestion,
          ),
          (null, null) => _LobbyStage(
            key: const ValueKey('lobby'),
            game: game,
            joinUri: joinUri,
            wifi: state.guestWifi,
          ),
        },
      ),
    );
  }
}

// --------------------------------------------------------------- jeopardy ---

class _FinalReviewStage extends StatefulWidget {
  const _FinalReviewStage({required this.game, required this.state, super.key});

  final GameState game;
  final SpectatorSessionState state;

  @override
  State<_FinalReviewStage> createState() => _FinalReviewStageState();
}

class _FinalReviewStageState extends State<_FinalReviewStage> {
  int _index = 0;
  bool _paused = false;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 12), (_) {
      if (!_paused && widget.game.roundHistory.length > 1) _move(1);
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  void _move(int delta) {
    setState(() {
      _index = (_index + delta) % widget.game.roundHistory.length;
    });
  }

  @override
  Widget build(BuildContext context) {
    final rounds = widget.game.roundHistory;
    final round = rounds[_index % rounds.length];
    final reviewGame = widget.game.copyWith(round: round, tvMediaPaused: false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                context.tr('Quiz-Auflösung · {0} / {1}', [
                  _index + 1,
                  rounds.length,
                ]),
                style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            IconButton(
              tooltip: context.tr('Vorherige Lösung'),
              icon: const Icon(Icons.navigate_before, size: 32),
              onPressed: rounds.length > 1 ? () => _move(-1) : null,
            ),
            IconButton(
              tooltip: context.tr(
                _paused
                    ? 'Automatischen Wechsel fortsetzen'
                    : 'Automatischen Wechsel pausieren',
              ),
              icon: Icon(_paused ? Icons.play_arrow : Icons.pause, size: 32),
              onPressed: rounds.length > 1
                  ? () => setState(() => _paused = !_paused)
                  : null,
            ),
            IconButton(
              tooltip: context.tr('Nächste Lösung'),
              icon: const Icon(Icons.navigate_next, size: 32),
              onPressed: rounds.length > 1 ? () => _move(1) : null,
            ),
          ],
        ),
        const SizedBox(height: 16),
        Expanded(
          child: _QuestionStage(
            key: ValueKey('review-round-$_index'),
            game: reviewGame,
            question: round.question!,
            state: widget.state.copyWith(game: reviewGame),
            review: true,
          ),
        ),
      ],
    );
  }
}

/// The board between two questions: whose turn it is and what is left.
class _JeopardyBoardStage extends StatelessWidget {
  const _JeopardyBoardStage({
    required this.game,
    required this.jeopardy,
    required this.joinUri,
    this.onPick,
    super.key,
  });

  final ValueChanged<String>? onPick;

  final GameState game;
  final JeopardyState jeopardy;
  final Uri? joinUri;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final picker = game.teams[jeopardy.currentTeamId];
    final remaining = jeopardy.board.questionIds
        .where((id) => !game.completedQuestionIds.contains(id))
        .length;
    final isOpening = game.completedQuestionIds.isEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 32,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (remaining == 0)
              Text(
                context.tr("Board cleared — check the standings!"),
                style: theme.textTheme.headlineLarge?.copyWith(fontSize: 48),
              )
            else if (tvInstruction(context.tr, game) case final instruction?)
              _Pill(
                label: instruction.text,
                color: scheme.surfaceContainerHighest,
                dotColor: picker == null
                    ? scheme.primary
                    : paintedTeamColor(context, picker.colorValue),
              ),
            if (isOpening && joinUri != null && !isInternetSession(joinUri!))
              Text(
                context.tr("Join: {0}", [joinUri!.authority]),
                style: theme.textTheme.titleLarge?.copyWith(
                  fontSize: 30,
                  fontWeight: FontWeight.w700,
                  color: scheme.primary,
                ),
              ),
          ],
        ),
        const SizedBox(height: 24),
        Expanded(
          child: JeopardyBoardView(
            board: jeopardy.board,
            completedQuestionIds: game.completedQuestionIds,
            winners: game.questionWinners,
            pendingQuestionId: jeopardy.pendingPickQuestionId,
            onSelect: onPick,
            style: JeopardyBoardStyle.tv,
          ),
        ),
      ],
    );
  }
}

class _DailyDoubleStage extends StatelessWidget {
  const _DailyDoubleStage({
    required this.game,
    required this.jeopardy,
    super.key,
  });

  final GameState game;
  final JeopardyState jeopardy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final id = jeopardy.pendingDailyDoubleId;
    final category = id == null ? null : jeopardy.board.categoryNameOf(id);
    final pickerName = game.participantName(jeopardy.currentTeamId);

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.star, size: 200, color: scheme.tertiary),
          const SizedBox(height: 16),
          Text(
            context.tr("DAILY DOUBLE"),
            style: theme.textTheme.displayLarge?.copyWith(
              fontSize: 120,
              color: scheme.tertiary,
            ),
          ),
          const SizedBox(height: 24),
          if (category != null)
            _Pill(
              label: category,
              color: scheme.tertiaryContainer,
              foreground: scheme.onTertiaryContainer,
            ),
          const SizedBox(height: 32),
          Text(
            tvInstruction(context.tr, game)?.text ??
                context.tr('{0} legt den Einsatz fest.', [
                  pickerName ?? context.tr('The picking team'),
                ]),
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineMedium?.copyWith(
              fontSize: 56,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

/// Takes the place of the QR code while no server runs (TV preview).
class _NoServerYet extends StatelessWidget {
  const _NoServerYet();

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('tv-no-server'),
    padding: const EdgeInsets.all(32),
    decoration: BoxDecoration(
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
      borderRadius: BorderRadius.circular(QuizmoRadius.xl),
    ),
    child: Text(
      context.tr(
        'Der Server läuft noch nicht. Der QR-Code erscheint, sobald er gestartet ist.',
      ),
      textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 30),
    ),
  );
}

class _LobbyStage extends StatelessWidget {
  const _LobbyStage({
    required this.game,
    required this.joinUri,
    this.wifi,
    super.key,
  });

  final GameState game;
  final Uri? joinUri;
  final GuestWifi? wifi;

  /// Before the first question the lobby shows the Wi-Fi code prominently;
  /// afterwards it shrinks into the corner below the standings.
  static bool isPregame(GameState game) =>
      game.round.question == null &&
      game.jeopardy == null &&
      !game.showFinalReview &&
      game.completedQuestionIds.isEmpty &&
      game.scores.history.isEmpty;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final online = game.connectedPlayers;
    final hasPlayed =
        game.completedQuestionIds.isNotEmpty || game.scores.history.isNotEmpty;
    const maxChips = 14;

    // Scales down instead of overflowing when both QR codes and a long
    // roster compete for the stage.
    return LayoutBuilder(
      builder: (context, constraints) => FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: constraints.maxWidth,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // The quiz's own logo (#97) stands above the poster line.
              if (game.design.logo != null) ...[
                DesignLogo(design: game.design, height: 180),
                const SizedBox(height: QuizmoSpace.xxl),
              ],
              // The poster line: one line, as wide as the stage allows.
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  hasPlayed
                      ? context.tr("Next question coming up…")
                      : context.tr("Get ready to play!"),
                  maxLines: 1,
                  style: theme.textTheme.displayLarge?.copyWith(
                    fontSize: 92,
                    color: scheme.primary,
                  ),
                ),
              ),
              // Beside the player's ticket, which has it too.
              if (isPregame(game) && !StageBeside.of(context))
                const SizedBox(
                  width: 900,
                  child: MediaPreloadView(large: true),
                ),
              // Whoever sees this on the own screen is in already.
              if (!StageBeside.of(context))
                const SizedBox(height: QuizmoSpace.xxxl),
              if (StageBeside.of(context))
                const SizedBox.shrink()
              else if (wifi case final wifi? when isPregame(game))
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _QrStep(
                      step: 1,
                      title: context.tr('Connect to the Wi-Fi'),
                      data: wifi.toQrPayload(),
                      semanticsLabel: context.tr(
                        'QR code to connect to the Wi-Fi {0}',
                        [wifi.ssid],
                      ),
                      caption: wifi.ssid,
                      detail: wifi.security == WifiSecurity.open
                          ? context.tr('No password')
                          : context.tr('Password: {0}', [wifi.password]),
                    ),
                    const SizedBox(width: 72),
                    if (joinUri case final joinUri?)
                      _QrStep(
                        step: 2,
                        title: context.tr('Scan to join with your phone'),
                        data: joinUri.toString(),
                        semanticsLabel: context.tr('QR code to join at {0}', [
                          joinUri,
                        ]),
                        caption: joinUri.authority,
                        isGoal: true,
                      )
                    else
                      const _NoServerYet(),
                  ],
                )
              else if (joinUri == null)
                const _NoServerYet()
              else if (_RoomCodeSteps.codeFor(game, joinUri) case final code?)
                _RoomCodeSteps(joinUri: joinUri!, code: code)
              else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    // The ticket booth: the code is the brightest thing on
                    // the stage, framed by bulbs that chase once.
                    MarqueeFrame(
                      bulb: 12,
                      gap: 22,
                      inset: 28,
                      radius: QuizmoRadius.xl,
                      chaseFor: const Duration(seconds: 4),
                      child: _TvQrCode(
                        data: joinUri!.toString(),
                        size: 320,
                        semanticsLabel: context.tr("QR code to join at {0}", [
                          joinUri!,
                        ]),
                      ),
                    ),
                    const SizedBox(width: QuizmoSpace.xxxl),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            context.tr("Scan to join with your phone"),
                            style: theme.textTheme.headlineMedium?.copyWith(
                              fontSize: 46,
                            ),
                          ),
                          const SizedBox(height: QuizmoSpace.xxl),
                          // The address of an internet server alone leads to
                          // its start page, not into the room, and nobody
                          // types the name of the room.
                          Text(
                            isInternetSession(joinUri!)
                                ? context.tr(
                                    'oder den Einladungslink der Spielleitung öffnen',
                                  )
                                : context.tr("or open"),
                            style: theme.textTheme.bodyLarge?.copyWith(
                              fontSize: 28,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          if (!isInternetSession(joinUri!)) ...[
                            const SizedBox(height: QuizmoSpace.xs),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                joinUri!.authority,
                                maxLines: 1,
                                style: theme.textTheme.headlineLarge?.copyWith(
                                  fontSize: 64,
                                  color: scheme.primary,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              // The next quiz of the same lobby: the overall standing so far
              // (#141, #143).
              if (isPregame(game) && !game.lobbyTotals.isEmpty) ...[
                const SizedBox(height: QuizmoSpace.xxxl),
                SizedBox(
                  width: 900,
                  child: LobbyTotalsView(
                    game: game,
                    totals: game.lobbyTotals,
                    maxRows: 5,
                    scale: 1.6,
                  ),
                ),
              ],
              const SizedBox(height: QuizmoSpace.xxxl),
              Text(
                online.isEmpty
                    ? context.tr("Waiting for the first player…")
                    : context.tr("{0} {1} online", [
                        online.length,
                        online.length == 1
                            ? context.tr("player")
                            : context.tr("players"),
                      ]),
                style: theme.textTheme.titleMedium?.copyWith(
                  fontSize: 32,
                  fontWeight: online.isEmpty
                      ? FontWeight.w400
                      : FontWeight.w700,
                  color: online.isEmpty
                      ? scheme.onSurfaceVariant
                      : scheme.onSurface,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: QuizmoSpace.lg),
              Wrap(
                spacing: QuizmoSpace.md,
                runSpacing: QuizmoSpace.md,
                children: [
                  // Everyone who joins arrives on the stage once.
                  for (final player in online.take(maxChips))
                    _Entrance(
                      key: ValueKey('lobby-player-${player.id}'),
                      child: _RosterChip(
                        playerId: player.id,
                        label: player.name,
                        color: switch (game.teams[player.teamId]) {
                          final team? => paintedTeamColor(
                            context,
                            team.colorValue,
                          ),
                          null => scheme.primary,
                        },
                      ),
                    ),
                  if (online.length > maxChips)
                    _RosterChip(label: '+${online.length - maxChips}'),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// White framed QR code: scanners need contrast, whatever the theme.
class _TvQrCode extends StatelessWidget {
  const _TvQrCode({
    required this.data,
    required this.size,
    required this.semanticsLabel,
  });

  final String data;
  final double size;
  final String semanticsLabel;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      // QR codes stay black on white with a quiet zone, whatever the theme.
      color: Colors.white,
      borderRadius: BorderRadius.circular(size / 14),
      // Keeps its edge on a light stage.
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
    ),
    padding: EdgeInsets.all(size / 14),
    child: QrImageView(
      data: data,
      size: size,
      padding: EdgeInsets.zero,
      backgroundColor: Colors.white,
      errorCorrectionLevel: QrErrorCorrectLevel.M,
      semanticsLabel: semanticsLabel,
    ),
  );
}

/// One numbered step of the pre-game lobby: Wi-Fi first, then the quiz.
class _QrStep extends StatelessWidget {
  const _QrStep({
    required this.step,
    required this.title,
    required this.data,
    required this.semanticsLabel,
    required this.caption,
    this.detail,
    this.qrSize = 240,
    this.isGoal = false,
  });

  /// Step number; `null` hides the badge (only one step shown).
  final int? step;
  final String title;
  final String data;
  final String semanticsLabel;
  final String caption;
  final String? detail;
  final double qrSize;

  /// The step that gets people into the quiz; its address is the call to
  /// action of the lobby.
  final bool isGoal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return SizedBox(
      width: 440,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            // Room for two lines, so both codes start at the same height.
            height: 76,
            child: Row(
              children: [
                if (step case final step?) ...[
                  Container(
                    width: 64,
                    height: 64,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: scheme.primary,
                      borderRadius: BorderRadius.circular(QuizmoRadius.lg),
                    ),
                    child: Text(
                      '$step',
                      style: theme.textTheme.headlineMedium?.copyWith(
                        fontSize: 40,
                        height: 1,
                        color: scheme.onPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: QuizmoSpace.lg),
                ],
                Flexible(
                  child: Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontSize: 30,
                      fontWeight: FontWeight.w700,
                      height: 1.2,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: QuizmoSpace.sm),
          MarqueeFrame(
            bulb: 10,
            gap: 20,
            inset: 22,
            radius: QuizmoRadius.xl,
            // Only the way into the quiz chases, and only once.
            chaseFor: isGoal ? const Duration(seconds: 4) : Duration.zero,
            child: _TvQrCode(
              data: data,
              size: qrSize,
              semanticsLabel: semanticsLabel,
            ),
          ),
          const SizedBox(height: QuizmoSpace.sm),
          Text(
            caption,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.headlineMedium?.copyWith(
              fontSize: 40,
              color: isGoal ? scheme.primary : scheme.onSurface,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if (detail case final detail?)
            Text(
              detail,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyLarge?.copyWith(
                fontSize: 26,
                color: scheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}

/// The two codes of an encrypted room (#228), when the host shows the room code
/// on the TV: the invitation opens Quizmo in a browser, the room code holds
/// the key and is read in Quizmo only. Never one code: a link would hand the
/// key to the page of a sign-in.
class _RoomCodeSteps extends StatelessWidget {
  const _RoomCodeSteps({
    required this.joinUri,
    required this.code,
    this.stacked = false,
  });

  final Uri joinUri;
  final RoomCode code;

  /// Below each other, in the narrow column beside the Jeopardy board.
  final bool stacked;

  /// The code to show, `null` when the host hides it, the room is not
  /// encrypted or this screen has no key.
  static RoomCode? codeFor(GameState game, Uri? joinUri) =>
      game.tvRoomCode ? roomCodeOf(joinUri) : null;

  @override
  Widget build(BuildContext context) {
    final size = stacked ? 220.0 : 280.0;
    return Flex(
      key: const ValueKey('tv-room-code'),
      direction: stacked ? Axis.vertical : Axis.horizontal,
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _QrStep(
          step: 1,
          title: context.tr('Mit der Kamera-App scannen'),
          data: joinUri.toString(),
          semanticsLabel: context.tr('QR code to join at {0}', [joinUri]),
          caption: context.tr('Einladung'),
          detail: context.tr('Öffnet Quizmo im Browser'),
          qrSize: size,
        ),
        // Far enough apart that a phone sees one at a time.
        SizedBox.square(dimension: stacked ? 36 : 120),
        _QrStep(
          step: 2,
          title: context.tr('Danach in Quizmo scannen'),
          data: code.text,
          semanticsLabel: context.tr('QR-Code mit dem Raum-Code'),
          caption: context.tr('Raum-Code'),
          detail: context.tr('In der Quizmo-App genügt dieser Code'),
          qrSize: size,
          isGoal: true,
        ),
      ],
    );
  }
}

/// A player in the lobby roster, marked with the colour of the team.
class _RosterChip extends StatelessWidget {
  const _RosterChip({required this.label, this.color, this.playerId});

  /// Whose picture goes first (#167).
  final String? playerId;

  final String label;

  /// Team colour; `null` for players without a team and the "+n" chip.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: QuizmoSpace.xl,
        vertical: QuizmoSpace.md,
      ),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(QuizmoRadius.pill),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (color case final color?) ...[
            Container(
              width: 16,
              height: 16,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: QuizmoSpace.md),
          ],
          PlayerAvatar(playerId, size: 44, gap: QuizmoSpace.md),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(
                fontSize: 26,
                fontWeight: FontWeight.w600,
                height: 1.2,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Join codes beside the Jeopardy board before the first question.
class _JoinColumn extends StatelessWidget {
  const _JoinColumn({required this.joinUri, required this.game, this.wifi});

  final GuestWifi? wifi;
  final Uri? joinUri;
  final GameState game;

  /// The board is shown but nothing was played yet.
  static bool isJeopardyOpening(GameState game) =>
      game.jeopardy != null &&
      game.jeopardy!.pendingDailyDoubleId == null &&
      game.round.question == null &&
      !game.showFinalReview &&
      game.completedQuestionIds.isEmpty &&
      game.scores.history.isEmpty;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final online = game.connectedPlayers.length;
    final wifi = this.wifi;
    return _TvPanel(
      padding: 24,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (wifi != null) ...[
              _QrStep(
                step: 1,
                title: context.tr('Connect to the Wi-Fi'),
                data: wifi.toQrPayload(),
                semanticsLabel: context.tr(
                  'QR code to connect to the Wi-Fi {0}',
                  [wifi.ssid],
                ),
                caption: wifi.ssid,
                detail: wifi.security == WifiSecurity.open
                    ? context.tr('No password')
                    : context.tr('Password: {0}', [wifi.password]),
                qrSize: 200,
              ),
              const SizedBox(height: 28),
            ],
            if (_RoomCodeSteps.codeFor(game, joinUri) case final code?)
              _RoomCodeSteps(joinUri: joinUri!, code: code, stacked: true)
            else if (joinUri case final joinUri?)
              _QrStep(
                step: wifi == null ? null : 2,
                title: context.tr('Scan to join with your phone'),
                data: joinUri.toString(),
                semanticsLabel: context.tr('QR code to join at {0}', [joinUri]),
                caption: joinUri.authority,
                qrSize: wifi == null ? 300 : 200,
                isGoal: true,
              )
            else
              const _NoServerYet(),
            const SizedBox(height: 20),
            Text(
              online == 0
                  ? context.tr("Waiting for the first player…")
                  : context.tr("{0} {1} online", [
                      online,
                      online == 1
                          ? context.tr("player")
                          : context.tr("players"),
                    ]),
              style: theme.textTheme.titleMedium?.copyWith(
                fontSize: 30,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Small Wi-Fi code in the corner while the game is running.
class _WifiCorner extends StatelessWidget {
  const _WifiCorner({required this.wifi});

  final GuestWifi wifi;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return _TvPanel(
      padding: 16,
      child: Row(
        children: [
          _TvQrCode(
            data: wifi.toQrPayload(),
            size: 112,
            semanticsLabel: context.tr('QR code to connect to the Wi-Fi {0}', [
              wifi.ssid,
            ]),
          ),
          const SizedBox(width: 20),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Icon(Icons.wifi, size: 30, color: scheme.primary),
                    const SizedBox(width: 10),
                    Text(
                      context.tr('Guest Wi-Fi'),
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontSize: 24,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  wifi.ssid,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.headlineSmall?.copyWith(fontSize: 30),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _QuestionStage extends StatelessWidget {
  const _QuestionStage({
    required this.game,
    required this.question,
    required this.state,
    this.review = false,
    super.key,
  });

  /// In the final review nothing plays by itself.
  final bool review;

  MediaPlayback _playback({bool silent = false}) =>
      review ? MediaPlayback.stopped : MediaPlayback.onTv(game, silent: silent);

  final GameState game;
  final Question question;
  final SpectatorSessionState state;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final round = game.round;
    final isRevealed = round.status == RoundStatus.revealed;
    // Local copy: public fields are not promoted by the switch below.
    final current = question;
    final jeopardy = game.jeopardy;
    final boardCategory = jeopardy?.board.categoryNameOf(question.id);
    final picker = game.teams[jeopardy?.currentTeamId];
    final pickerName = game.participantName(jeopardy?.currentTeamId);
    // After the reveal the solution media replace those of the question,
    // unless the host switches back to them.
    final visible = visibleQuestionMedia(
      question,
      round.status,
      questionSide: round.showsQuestionMedia,
    );
    final hasMedia = visible.question || visible.solution;
    // On a player's own screen the options stand in the controls next to the
    // stage; here they come with the solution.
    final beside = StageBeside.of(context);
    final answeredBeside =
        beside &&
        !isRevealed &&
        switch (current) {
          MultipleChoiceQuestion() ||
          OrderingQuestion() ||
          MatchingQuestion() ||
          ShortAnswerQuestion() ||
          EstimationQuestion() ||
          TrueFalseQuestion() => true,
          BuzzerQuestion() ||
          ImagePinQuestion() ||
          CreativeQuestion() ||
          LocationQuestion() => false,
        };
    // Next to media only what has something to read: options, items, who
    // buzzed, the solution.
    final listsAnswers =
        isRevealed ||
        !answeredBeside &&
            switch (current) {
              MultipleChoiceQuestion() ||
              OrderingQuestion() ||
              MatchingQuestion() => true,
              BuzzerQuestion() => round.buzzerQueue.isNotEmpty,
              // The picture is the question: it is always on stage.
              ImagePinQuestion() => true,
              // The gallery once the answers closed.
              CreativeQuestion() => round.gallery.isNotEmpty,
              ShortAnswerQuestion() ||
              LocationQuestion() ||
              EstimationQuestion() ||
              TrueFalseQuestion() => false,
            };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Wrap(
                spacing: 16,
                runSpacing: 12,
                children: [
                  if (game.poker case final poker?)
                    _Pill(
                      label: poker.betting
                          ? context.tr("POKERCHIPS · EINSÄTZE")
                          : context.tr("POKERCHIPS · ANTWORTEN"),
                      color: scheme.primaryContainer,
                      foreground: scheme.onPrimaryContainer,
                    ),
                  // Labels stay quiet: the prompt is the hero.
                  if (boardCategory ?? question.category case final category?)
                    _Pill(
                      label: category,
                      color: scheme.primaryContainer,
                      foreground: scheme.onPrimaryContainer,
                    ),
                  if (!isRevealed)
                    if (hintStatusText(context, game) case final hints?)
                      _Pill.quiet(label: hints),
                  if (jeopardy != null && jeopardy.hasActiveQuestion) ...[
                    _Pill.quiet(
                      label: context.tr("{0} pts", [jeopardy.activePoints]),
                    ),
                    if (jeopardy.activeIsDailyDouble)
                      _Pill(
                        label: context.tr("DAILY DOUBLE"),
                        color: scheme.tertiaryContainer,
                        foreground: scheme.onTertiaryContainer,
                        dotColor: scheme.tertiary,
                      ),
                  ] else
                    _Pill.quiet(label: context.tr(question.kindLabel)),
                ],
              ),
            ),
            const SizedBox(width: 16),
            // Nobody can answer yet while the teams place their stakes.
            if (!(game.poker?.betting ?? false))
              _RoundStatusPill(status: round.status),
          ],
        ),
        SizedBox(height: hasMedia ? 16 : 32),
        TvPrompt(
          key: const ValueKey('tv-prompt'),
          prompt: question.prompt,
          // Media are the centre of attention.
          lines: hasMedia ? 3 : 6,
          style: theme.textTheme.headlineLarge?.copyWith(
            fontSize: math.min(
              // The visible text decides, not the Markdown characters.
              _promptSize(markdownToPlain(question.prompt).length),
              hasMedia ? 48 : double.infinity,
            ),
            fontWeight: FontWeight.w800,
            letterSpacing: -1.2,
            height: 1.12,
          ),
        ),
        SizedBox(height: hasMedia ? 8 : 16),
        TvInstructionLine(
          game: game,
          color:
              jeopardy?.hasActiveQuestion == true &&
                  !round.buzzerOpenForAll &&
                  picker != null
              ? paintedTeamColor(context, picker.colorValue)
              : null,
        ),
        SizedBox(height: hasMedia ? 8 : 12),
        if (game.poker case final poker?
            when poker.betting && game.totalQuestionCount > 0) ...[
          Text(
            poker.startingChips < game.totalQuestionCount
                ? context.tr(
                    "Budget-Tipp: {0} Startchips für {1} Fragen reichen nicht für 1 Chip pro Frage. Plant Fragen zum Aussetzen ein.",
                    [poker.startingChips, game.totalQuestionCount],
                  )
                : context.tr(
                    "Budget-Tipp ab Quizstart: höchstens {0} Chips pro Frage ({1} Startchips / {2} Fragen). So reichen die Chips bis zur letzten Frage, auch wenn jede Antwort falsch ist.",
                    [
                      poker.startingChips ~/ game.totalQuestionCount,
                      poker.startingChips,
                      game.totalQuestionCount,
                    ],
                  ),
            style: theme.textTheme.bodyLarge?.copyWith(
              fontSize: 22,
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
        ],
        for (final line in [
          ...knockoutLines(context, game).take(1),
          ...jokerPlayLines(context, game).take(4),
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              line,
              style: theme.textTheme.titleLarge?.copyWith(
                fontSize: 26,
                fontWeight: FontWeight.w700,
                color: scheme.tertiary,
              ),
            ),
          ),
        // The slot is always reserved so the answers do not jump when the
        // clock disappears after the reveal.
        SizedBox(
          height: 56,
          child:
              round.status == RoundStatus.acceptingAnswers &&
                  question.hasTimeLimit &&
                  !(game.poker?.betting ?? false)
              // Five times a second only this strip is painted (#216).
              ? RepaintBoundary(
                  child: _CountdownBar(state: state, limit: question.timeLimit),
                )
              : null,
        ),
        SizedBox(height: hasMedia ? 8 : 28),
        if (round.answerDeadlineMicros case final deadline?)
          AnswerCountdownBanner(
            deadlineMicros: deadline,
            hostNowMicros: () => state.hostNowMicros(steadyNow()),
            fontSize: 26,
          ),
        if (!isRevealed && game.onTurnAnswers.isNotEmpty) ...[
          _OnTurnAnswerBanner(
            game: game,
            question: question,
            name: pickerName,
            color: picker == null
                ? scheme.primary
                : paintedTeamColor(context, picker.colorValue),
          ),
          const SizedBox(height: 20),
        ],
        // Beside the stage the hints are complete and next to the answer.
        if (!isRevealed && !beside && round.shownHints.isNotEmpty) ...[
          _HintStrip(game: game),
          const SizedBox(height: 20),
        ],
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Media come first in this row in every phase, so a running
              // video keeps its state when a hint or the solution appears.
              if (hasMedia)
                Expanded(
                  flex: 3,
                  child: Column(
                    children: [
                      Expanded(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (visible.question)
                              Expanded(
                                flex: 2,
                                child: QuestionMediaView(
                                  key: ValueKey(
                                    'question-media-${question.id}',
                                  ),
                                  media: question.stageMedia,
                                  revealRound: round,
                                  fill: true,
                                  playback: _playback(
                                    silent: latestHintPlays(round),
                                  ),
                                  playbackRevision: game.tvMediaRevision,
                                  commandRevision: game.tvMediaCommandRevision,
                                ),
                              ),
                            if (visible.solution) ...[
                              if (visible.question) const SizedBox(width: 24),
                              Expanded(
                                flex: 3,
                                child: QuestionMediaView(
                                  key: ValueKey(
                                    'solution-media-${question.id}',
                                  ),
                                  media: question.solutionMedia,
                                  fill: true,
                                  playback: _playback(),
                                  playbackRevision: game.tvMediaRevision,
                                  commandRevision: game.tvMediaCommandRevision,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      // Nothing to choose from: one line is enough.
                      if (!listsAnswers)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(
                            answerProgressText(context, game),
                            style: const TextStyle(fontSize: 26),
                          ),
                        ),
                    ],
                  ),
                ),
              if (hasMedia && listsAnswers) const SizedBox(width: 32),
              if (!hasMedia || listsAnswers)
                Expanded(
                  flex: hasMedia ? 2 : 3,
                  // Exhaustive over the sealed hierarchy: a new question type
                  // does not compile until the TV knows how to render it.
                  // Boards fill their space and are shrunk as a whole when
                  // little is left; text lists only shrink as far as needed.
                  child: switch (current) {
                    // Like the board of a buzzer: one sign, one line.
                    _ when answeredBeside => Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.how_to_vote_outlined,
                              size: 120,
                              color: scheme.onSurfaceVariant,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              answerProgressText(context, game),
                              key: const ValueKey('stage-answer-progress'),
                              style: theme.textTheme.headlineMedium?.copyWith(
                                fontSize: 44,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    // A revealed snowflake round has no right option to mark;
                    // it shows the answers by rarity like every other kind.
                    MultipleChoiceQuestion()
                        when !(isRevealed && round.snowflake != null) =>
                      _ShrinkToFit(
                        minHeight: hasMedia
                            ? 520
                            : _ShrinkToFit.defaultMinHeight,
                        child: _ChoiceBoard(
                          question: current,
                          game: game,
                          columns: hasMedia ? 1 : 2,
                          chosenColor: picker == null
                              ? scheme.primary
                              : paintedTeamColor(context, picker.colorValue),
                        ),
                      ),
                    CreativeQuestion() => _FitDown(
                      child: CreativeGallery(game: game, large: true),
                    ),
                    ImagePinQuestion() =>
                      isRevealed
                          ? ImagePinResultView(
                              game: game,
                              question: current,
                              large: true,
                            )
                          : PinPicture(question: current, revealRound: round),
                    LocationQuestion() when isRevealed => _ShrinkToFit(
                      minHeight: hasMedia ? 520 : _ShrinkToFit.defaultMinHeight,
                      child: LocationResultView(
                        game: game,
                        question: current,
                        large: true,
                      ),
                    ),
                    MultipleChoiceQuestion() ||
                    ShortAnswerQuestion() ||
                    OrderingQuestion() ||
                    MatchingQuestion() ||
                    EstimationQuestion() ||
                    LocationQuestion() ||
                    TrueFalseQuestion() => _FitDown(
                      // Read from the sofa: a few lines may be large.
                      grow: hasMedia || _resultLines(current, game) > 6
                          ? 1
                          : 1.4,
                      child: QuestionResultView(
                        question: current,
                        game: game,
                        tv: true,
                      ),
                    ),
                    BuzzerQuestion() => _ShrinkToFit(
                      minHeight: hasMedia ? 520 : _ShrinkToFit.defaultMinHeight,
                      child: _BuzzerBoard(question: current, game: game),
                    ),
                  },
                ),
              if (!isRevealed)
                if (round.shownHints.lastWithMedia case final hint?) ...[
                  const SizedBox(width: 32),
                  Expanded(
                    flex: 3,
                    child: QuestionMediaView(
                      key: ValueKey(
                        'hint-media-${round.shownHints.indexOf(hint)}',
                      ),
                      media: hint.media,
                      fill: true,
                      playback: _playback(silent: !latestHintPlays(round)),
                      playbackRevision: game.tvMediaRevision,
                      commandRevision: game.tvMediaCommandRevision,
                    ),
                  ),
                ],
            ],
          ),
        ),
        if (isRevealed) _AwardsRow(game: game, questionId: question.id),
      ],
    );
  }

  /// About how many lines `QuestionResultView` shows on the TV.
  static int _resultLines(Question question, GameState game) =>
      game.round.status == RoundStatus.revealed
      ? 2 + game.round.answers.length
      : switch (question) {
          OrderingQuestion(:final items) => items.length,
          MatchingQuestion(:final leftItems, :final rightItems) => math.max(
            leftItems.length,
            rightItems.length,
          ),
          _ => 1,
        };

  /// Picks the largest type size that still lets the prompt fit.
  static double _promptSize(int length) => switch (length) {
    <= 60 => 76,
    <= 120 => 64,
    <= 200 => 52,
    _ => 44,
  };
}

/// Scales [child] down when hints leave less than [minHeight] for it, so the
/// answers stay complete on the canvas instead of overflowing.
class _ShrinkToFit extends StatelessWidget {
  const _ShrinkToFit({required this.child, this.minHeight = defaultMinHeight});

  final Widget child;
  final double minHeight;

  static const double defaultMinHeight = 400;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final height = constraints.maxHeight;
      if (height >= minHeight || height <= 0) return child;
      return FittedBox(
        child: SizedBox(
          width: constraints.maxWidth * minHeight / height,
          height: minHeight,
          child: child,
        ),
      );
    },
  );
}

/// Scales text content down until all of it is visible without scrolling.
class _FitDown extends StatelessWidget {
  const _FitDown({required this.child, this.grow = 1});

  final Widget child;

  /// Up to how much larger short content gets when there is room for it.
  final double grow;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => FittedBox(
      fit: grow > 1 ? BoxFit.contain : BoxFit.scaleDown,
      alignment: Alignment.topLeft,
      child: SizedBox(width: constraints.maxWidth / grow, child: child),
    ),
  );
}

extension on List<QuestionHint> {
  /// The newest hint that has media.
  QuestionHint? get lastWithMedia =>
      where((hint) => hint.media.isNotEmpty).lastOrNull;
}

/// The texts of the hints shown last; the canvas cannot scroll, so at most
/// three of them.
class _HintStrip extends StatelessWidget {
  const _HintStrip({required this.game});

  final GameState game;

  static const _maxHints = 3;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final shown = game.round.shownHints;
    final first = shown.length > _maxHints ? shown.length - _maxHints : 0;
    return Container(
      key: const ValueKey('tv-hints'),
      padding: const EdgeInsets.symmetric(
        horizontal: QuizmoSpace.xl,
        vertical: QuizmoSpace.md,
      ),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(QuizmoRadius.lg),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, hint) in shown.indexed.skip(first))
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  index == shown.length - 1
                      ? Icons.lightbulb
                      : Icons.lightbulb_outline,
                  size: 32,
                  color: index == shown.length - 1
                      ? scheme.primary
                      : scheme.onSurfaceVariant,
                ),
                const SizedBox(width: QuizmoSpace.lg),
                Expanded(
                  child: QuizMarkdown(
                    isBlankMarkdown(hint.text)
                        ? hintTitle(context, game, index)
                        : '${hintTitle(context, game, index)}: ${hint.text}',
                    // Only the newest hint gets room for a second line.
                    maxLines: index == shown.length - 1 ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontSize: 28,
                      height: 1.1,
                      fontWeight: index == shown.length - 1
                          ? FontWeight.w700
                          : FontWeight.w400,
                      color: index == shown.length - 1
                          ? scheme.onSurface
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _RoundStatusPill extends StatelessWidget {
  const _RoundStatusPill({required this.status});

  final RoundStatus status;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = QuizmoColors.of(context);
    return switch (status) {
      RoundStatus.idle => const SizedBox.shrink(),
      RoundStatus.acceptingAnswers => _Pill(
        label: context.tr("OPEN"),
        color: colors.successContainer,
        foreground: colors.onSuccessContainer,
        dotColor: colors.success,
      ),
      RoundStatus.locked => _Pill(
        label: context.tr("LOCKED"),
        color: colors.warningContainer,
        foreground: colors.onWarningContainer,
        dotColor: colors.warning,
      ),
      RoundStatus.revealed => _Pill(
        label: context.tr("SOLUTION"),
        color: scheme.primaryContainer,
        foreground: scheme.onPrimaryContainer,
        dotColor: scheme.primary,
      ),
    };
  }
}

// ------------------------------------------------------------- countdown ---

class _CountdownBar extends StatefulWidget {
  const _CountdownBar({required this.state, required this.limit});

  final SpectatorSessionState state;
  final Duration limit;

  @override
  State<_CountdownBar> createState() => _CountdownBarState();
}

class _CountdownBarState extends State<_CountdownBar> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(
      const Duration(milliseconds: 200),
      (_) => setState(() {}),
    );
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final remaining = widget.state.remainingTime(steadyNow());
    if (remaining == null) return const SizedBox.shrink();

    final fraction = widget.limit.inMicroseconds == 0
        ? 0.0
        : (remaining.inMicroseconds / widget.limit.inMicroseconds).clamp(
            0.0,
            1.0,
          );
    // The last seconds turn red: the one thing the room must not miss.
    final isUrgent = remaining <= const Duration(seconds: 5);
    final accent = isUrgent ? scheme.tertiary : scheme.primary;

    if (remaining == Duration.zero &&
        widget.state.game?.round.hasSoftTimer == true) {
      return Text(
        context.tr("Zeit abgelaufen · Der Spielleiter beendet die Runde."),
        style: theme.textTheme.titleMedium?.copyWith(
          fontSize: 26,
          color: scheme.onSurfaceVariant,
        ),
      );
    }

    return Row(
      children: [
        Icon(
          isUrgent ? Icons.timer : Icons.timer_outlined,
          size: 44,
          color: accent,
        ),
        const SizedBox(width: QuizmoSpace.lg),
        // The fuse burns down from both ends.
        Expanded(
          child: FuseBar(remaining: fraction, urgent: isUrgent, height: 14),
        ),
        const SizedBox(width: QuizmoSpace.xl),
        SizedBox(
          width: 160,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Text(
              remaining == Duration.zero
                  ? context.tr("Time's up")
                  : '${(remaining.inMilliseconds / 1000).ceil()} s',
              maxLines: 1,
              style: theme.textTheme.headlineLarge?.copyWith(
                fontSize: remaining == Duration.zero ? 30 : 54,
                height: 1,
                color: isUrgent ? accent : scheme.onSurface,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ------------------------------------------------------- multiple choice ---

class _ChoiceBoard extends StatefulWidget {
  const _ChoiceBoard({
    required this.question,
    required this.game,
    required this.chosenColor,
    this.columns = 2,
  });

  /// One column next to media, two otherwise.
  final int columns;

  final MultipleChoiceQuestion question;
  final GameState game;

  /// Colour of the team whose pick is shown on the options.
  final Color chosenColor;

  @override
  State<_ChoiceBoard> createState() => _ChoiceBoardState();
}

/// Holds the solution back for one beat when the round is revealed: a
/// drumroll, then the right answer lights up and the others dim. Only the
/// look waits; the snapshot is shown as it is, and a board that is built
/// already revealed (or with "reduce motion") shows the solution at once.
class _ChoiceBoardState extends State<_ChoiceBoard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _drumroll = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 750),
  );

  MultipleChoiceQuestion get question => widget.question;
  GameState get game => widget.game;
  Color get chosenColor => widget.chosenColor;
  int get columns => widget.columns;

  @override
  void didUpdateWidget(_ChoiceBoard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final was = oldWidget.game.round.status == RoundStatus.revealed;
    final now = widget.game.round.status == RoundStatus.revealed;
    if (!was &&
        now &&
        oldWidget.question.id == widget.question.id &&
        !QuizmoMotion.reduced(context)) {
      _drumroll.forward(from: 0);
    } else if (!now) {
      _drumroll.stop();
    }
  }

  @override
  void dispose() {
    _drumroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _drumroll,
    builder: (context, _) => _board(context),
  );

  Widget _board(BuildContext context) {
    final theme = Theme.of(context);
    final round = game.round;
    final isRevealed =
        round.status == RoundStatus.revealed && !_drumroll.isAnimating;
    final options = question.options;

    final tally = <String, int>{};
    for (final answer
        in round.answers.values.whereType<MultipleChoiceAnswer>()) {
      for (final id in answer.selectedOptionIds) {
        tally[id] = (tally[id] ?? 0) + 1;
      }
    }

    // The pick of the participant on turn is public right away.
    final chosen = {
      for (final answer in game.onTurnAnswers.whereType<MultipleChoiceAnswer>())
        ...answer.selectedOptionIds,
    };

    Widget tile(int index) => _ChoiceTile(
      letter: String.fromCharCode(0x41 + index),
      label: options[index].label,
      chosenColor: chosen.contains(options[index].id) ? chosenColor : null,
      // Per-option counts would let late players copy the crowd, so they are
      // only shown once the solution is public.
      votes: isRevealed ? tally[options[index].id] ?? 0 : null,
      verdict: !isRevealed
          ? _ChoiceVerdict.neutral
          : question.isCorrect(options[index].id)
          ? _ChoiceVerdict.correct
          : _ChoiceVerdict.wrong,
    );

    final rowCount = (options.length + columns - 1) ~/ columns;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Column(
            children: [
              for (var row = 0; row < rowCount; row++) ...[
                if (row > 0)
                  SizedBox(
                    height: columns == 1 ? QuizmoSpace.md : QuizmoSpace.xl,
                  ),
                Expanded(
                  child: Row(
                    // Tiles fill their cell: big targets for the eye.
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var column = 0; column < columns; column++) ...[
                        if (column > 0) const SizedBox(width: QuizmoSpace.xl),
                        Expanded(
                          child: row * columns + column < options.length
                              ? tile(row * columns + column)
                              : const SizedBox.shrink(),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        if (!isRevealed) ...[
          const SizedBox(height: QuizmoSpace.xl),
          Text(
            answerProgressText(context, game, sentence: true),
            style: theme.textTheme.titleMedium?.copyWith(
              fontSize: 30,
              fontWeight: FontWeight.w600,
              color: theme.colorScheme.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ],
    );
  }
}

enum _ChoiceVerdict { neutral, correct, wrong }

/// "Team X chose: …" while the round is open, so the room can follow the
/// participant on turn.
class _OnTurnAnswerBanner extends StatelessWidget {
  const _OnTurnAnswerBanner({
    required this.game,
    required this.question,
    required this.name,
    required this.color,
  });

  final GameState game;
  final Question question;
  final String? name;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final answers = game.onTurnAnswers;
    final current = question;
    final label = current is MultipleChoiceQuestion
        ? _optionLetters(current, answers)
        : [
            for (final answer in answers)
              answerLabel(answer, current, context: context),
          ].join(' / ');
    return Container(
      key: const ValueKey('tv-on-turn-answer'),
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 20),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.25),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: color, width: 4),
      ),
      child: Row(
        children: [
          Icon(Icons.touch_app, size: 52, color: color),
          const SizedBox(width: 24),
          Expanded(
            child: Text(
              context.tr('{0} hat gewählt: {1}', [
                name ?? context.tr('Der Teilnehmer'),
                label,
              ]),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.headlineMedium?.copyWith(
                fontSize: 40,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }

  static String _optionLetters(
    MultipleChoiceQuestion question,
    List<AnswerSubmission> answers,
  ) => [
    for (final answer in answers.whereType<MultipleChoiceAnswer>())
      for (final id in answer.selectedOptionIds)
        if (question.options.indexWhere((o) => o.id == id) case final i
            when i >= 0)
          '${String.fromCharCode(0x41 + i)} · ${question.options[i].label}',
  ].join(', ');
}

/// Width of the longest word of [text] in [style].
double _longestWord(BuildContext context, String text, TextStyle style) {
  final painter = TextPainter(textDirection: Directionality.of(context));
  var widest = 0.0;
  for (final word in text.split(RegExp(r'[\s-]+'))) {
    painter
      ..text = TextSpan(text: '$word-', style: style)
      ..layout();
    widest = math.max(widest, painter.width);
  }
  painter.dispose();
  return widest.ceilToDouble();
}

class _ChoiceTile extends StatelessWidget {
  const _ChoiceTile({
    required this.letter,
    required this.label,
    required this.verdict,
    this.votes,
    this.chosenColor,
  });

  final String letter;
  final String label;
  final _ChoiceVerdict verdict;
  final int? votes;

  /// Set when the participant on turn picked this option.
  final Color? chosenColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (fill, border, marker, onMarker, text) = switch (verdict) {
      _ChoiceVerdict.neutral => (
        scheme.surfaceContainerHigh,
        scheme.outlineVariant,
        scheme.surfaceContainerHighest,
        scheme.primary,
        scheme.onSurface,
      ),
      // The right answer lights up like the marquee.
      _ChoiceVerdict.correct => (
        QuizmoColors.of(context).marquee,
        QuizmoColors.of(context).marquee,
        QuizmoColors.of(context).onMarquee,
        QuizmoColors.of(context).marquee,
        QuizmoColors.of(context).onMarquee,
      ),
      // Still readable, but out of the light.
      _ChoiceVerdict.wrong => (
        scheme.surfaceContainer,
        scheme.outlineVariant,
        scheme.surfaceContainerHighest,
        scheme.onSurfaceVariant,
        scheme.onSurfaceVariant,
      ),
    };
    final chosen = chosenColor;
    final style = theme.textTheme.titleMedium!.copyWith(
      fontSize: 44,
      fontWeight: FontWeight.w700,
      height: 1.15,
      color: text,
    );

    return AnimatedContainer(
      duration: QuizmoMotion.of(context, QuizmoMotion.slow),
      curve: QuizmoMotion.move,
      padding: const EdgeInsets.symmetric(horizontal: QuizmoSpace.xl),
      decoration: BoxDecoration(
        color: chosen != null && verdict == _ChoiceVerdict.neutral
            ? Color.alphaBlend(chosen.withValues(alpha: 0.35), fill)
            : fill,
        borderRadius: BorderRadius.circular(QuizmoRadius.xl),
        border: Border.all(
          color: chosen ?? border,
          width: chosen != null
              ? 6
              : verdict == _ChoiceVerdict.correct
              ? 3
              : 1.5,
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Many options next to media leave flat tiles: the marker follows.
          final side = constraints.maxHeight.isFinite
              ? (constraints.maxHeight - QuizmoSpace.lg).clamp(40.0, 84.0)
              : 84.0;
          return Row(
            children: [
              Container(
                width: side,
                height: side,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: marker,
                  borderRadius: BorderRadius.circular(QuizmoRadius.lg),
                ),
                child: verdict == _ChoiceVerdict.correct
                    ? Icon(Icons.check, size: side * 0.68, color: onMarker)
                    : Text(
                        letter,
                        style: theme.textTheme.headlineMedium?.copyWith(
                          fontSize: side * 0.58,
                          height: 1,
                          color: onMarker,
                        ),
                      ),
              ),
              const SizedBox(width: QuizmoSpace.xl),
              Expanded(
                // A long option gets smaller instead of losing its end.
                child: LayoutBuilder(
                  builder: (context, box) => FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: ConstrainedBox(
                      // Never narrower than the longest word: it shrinks
                      // with the rest instead of breaking in the middle.
                      constraints: BoxConstraints(
                        maxWidth: math.max(
                          box.maxWidth,
                          _longestWord(context, label, style),
                        ),
                      ),
                      child: Text(
                        label,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: style,
                      ),
                    ),
                  ),
                ),
              ),
              if (chosen != null)
                Padding(
                  padding: const EdgeInsets.only(left: QuizmoSpace.lg),
                  child: Icon(Icons.touch_app, size: 56, color: chosen),
                ),
              if (verdict == _ChoiceVerdict.wrong)
                Padding(
                  padding: const EdgeInsets.only(left: QuizmoSpace.lg),
                  child: Icon(Icons.close, size: 44, color: scheme.error),
                ),
              if (votes case final count?)
                Padding(
                  padding: const EdgeInsets.only(left: QuizmoSpace.md),
                  child: Text(
                    '×$count',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontSize: 38,
                      fontWeight: FontWeight.w700,
                      color: text,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

// ---------------------------------------------------------------- buzzer ---

class _BuzzerBoard extends StatelessWidget {
  const _BuzzerBoard({required this.question, required this.game});

  final BuzzerQuestion question;
  final GameState game;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final round = game.round;
    final isRevealed = round.status == RoundStatus.revealed;
    final activeName = game.activePlayer?.name;

    if (round.duel?.isRunning ?? false) {
      return Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: SizedBox(
            width: 1034,
            child: DuelPanel(game: game, large: true),
          ),
        ),
      );
    }
    if (round.buzzerQueue.isEmpty && !isRevealed) {
      return BuzzerHoldBuilder(
        round: round,
        builder: (context, held) => _PulsingBuzzerHint(
          ready:
              round.status.acceptsInput &&
              !held &&
              !(game.poker?.betting ?? false),
          held: held,
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (round.status == RoundStatus.locked && round.duel != null)
          Padding(
            padding: const EdgeInsets.only(bottom: QuizmoSpace.sm),
            child: DuelPanel(game: game, large: true),
          ),
        if (round.status == RoundStatus.locked && activeName != null)
          Padding(
            padding: const EdgeInsets.only(bottom: QuizmoSpace.lg),
            child: Text(
              context.tr("{0} is answering…", [activeName]),
              style: theme.textTheme.headlineLarge?.copyWith(
                fontSize: 60,
                color: scheme.tertiary,
              ),
            ),
          ),
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 1060,
              child: Column(
                children: [
                  for (
                    var index = 0;
                    index < round.buzzerQueue.length && index < 5;
                    index++
                  )
                    _BuzzRow(
                      index: index,
                      playerId: round.buzzerQueue[index].playerId,
                      name:
                          game
                              .players[round.buzzerQueue[index].playerId]
                              ?.name ??
                          context.tr("Player"),
                      gap: round.gapToFastest(round.buzzerQueue[index]),
                      isActive:
                          round.activePlayerId ==
                              round.buzzerQueue[index].playerId &&
                          !isRevealed,
                      hasMissed: round.lockedOutPlayerIds.contains(
                        round.buzzerQueue[index].playerId,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        if (isRevealed && question.expectedAnswer != null)
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: QuizmoSpace.xxl,
              vertical: QuizmoSpace.xl,
            ),
            // The solution in marquee gold, like a right option.
            decoration: BoxDecoration(
              color: QuizmoColors.of(context).marquee,
              borderRadius: BorderRadius.circular(QuizmoRadius.xl),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.check_circle,
                  size: 64,
                  color: QuizmoColors.of(context).onMarquee,
                ),
                const SizedBox(width: QuizmoSpace.xl),
                Expanded(
                  child: Text(
                    question.expectedAnswer!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.headlineLarge?.copyWith(
                      fontSize: 56,
                      color: QuizmoColors.of(context).onMarquee,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _BuzzRow extends StatelessWidget {
  const _BuzzRow({
    required this.index,
    required this.playerId,
    required this.name,
    required this.gap,
    required this.isActive,
    required this.hasMissed,
  });

  final int index;
  final String playerId;
  final String name;
  final Duration gap;
  final bool isActive;
  final bool hasMissed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // The first buzzer wears the red accent; whoever else holds the floor
    // gets a gold edge; a miss steps out of the light.
    final isFirst = index == 0;
    final inRed = isFirst && !hasMissed;
    final foreground = hasMissed
        ? scheme.onSurfaceVariant
        : inRed
        ? scheme.onTertiaryContainer
        : scheme.onSurface;
    return Container(
      margin: const EdgeInsets.only(bottom: QuizmoSpace.md),
      padding: const EdgeInsets.symmetric(
        horizontal: QuizmoSpace.lg,
        vertical: QuizmoSpace.md,
      ),
      decoration: BoxDecoration(
        color: hasMissed
            ? scheme.surfaceContainer
            : inRed
            ? scheme.tertiaryContainer
            : scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(QuizmoRadius.lg),
        border: Border.all(
          color: inRed
              ? scheme.tertiary
              : isActive
              ? scheme.primary
              : scheme.outlineVariant,
          width: inRed || isActive ? 4 : 1.5,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 64,
            height: 64,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: isFirst
                  ? scheme.tertiary
                  : isActive
                  ? scheme.primary
                  : scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(QuizmoRadius.md),
            ),
            child: Text(
              '${index + 1}.',
              style: theme.textTheme.headlineMedium?.copyWith(
                fontSize: 40,
                color: isFirst
                    ? scheme.onTertiary
                    : isActive
                    ? scheme.onPrimary
                    : scheme.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(width: QuizmoSpace.xl),
          PlayerAvatar(playerId, size: 64, gap: QuizmoSpace.lg),
          Expanded(
            child: Text(
              name,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(
                fontSize: 44,
                height: 1.2,
                fontWeight: FontWeight.w700,
                color: foreground,
                decoration: hasMissed ? TextDecoration.lineThrough : null,
              ),
            ),
          ),
          if (hasMissed) ...[
            Icon(Icons.close, size: 44, color: scheme.error),
            const SizedBox(width: QuizmoSpace.lg),
          ] else if (isActive) ...[
            Icon(Icons.mic, size: 44, color: foreground),
            const SizedBox(width: QuizmoSpace.lg),
          ],
          Text(
            isFirst
                ? context.tr("FASTEST")
                : '+${formatMicrosAsMillis(gap.inMicroseconds)}',
            style: theme.textTheme.titleMedium?.copyWith(
              fontSize: 32,
              fontWeight: FontWeight.w700,
              letterSpacing: isFirst ? 1 : 0,
              color: inRed ? foreground : scheme.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _PulsingBuzzerHint extends StatefulWidget {
  const _PulsingBuzzerHint({required this.ready, this.held = false});
  final bool ready;

  /// The buzzer opens in a moment (#231).
  final bool held;

  @override
  State<_PulsingBuzzerHint> createState() => _PulsingBuzzerHintState();
}

class _PulsingBuzzerHintState extends State<_PulsingBuzzerHint>
    with SingleTickerProviderStateMixin {
  /// A few beats when the buzzers are armed, then the bolt stands still:
  /// the TV runs unattended and nothing loops without end.
  static const _beats = 4;

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900 * _beats),
    value: 1,
  );
  bool _wasReady = false;

  void _sync() {
    final ready = widget.ready && !QuizmoMotion.reduced(context);
    if (ready && !_wasReady) {
      _controller.forward(from: 0);
    } else if (!ready) {
      _controller.value = 1;
    }
    _wasReady = ready;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(_PulsingBuzzerHint oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: 1034,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedBuilder(
                animation: _controller,
                builder: (context, child) => Transform.scale(
                  // Whole beats, so the bolt ends at its resting size.
                  scale:
                      1 +
                      0.1 * math.sin(_controller.value * _beats * 2 * math.pi),
                  child: child,
                ),
                child: Icon(
                  widget.ready ? Icons.bolt : Icons.bolt_outlined,
                  size: 200,
                  color: widget.ready
                      ? scheme.primary
                      : scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: QuizmoSpace.lg),
              Text(
                context.tr(
                  widget.ready
                      ? "Buzzers are armed!"
                      : widget.held
                      ? "Gleich geht's los"
                      : "Mach dich bereit zu buzzern!",
                ),
                style: theme.textTheme.headlineLarge?.copyWith(fontSize: 64),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ----------------------------------------------------------------- awards ---

/// Points booked for the revealed question, so the room sees who scored.
class _AwardsRow extends StatelessWidget {
  const _AwardsRow({required this.game, required this.questionId});

  final GameState game;
  final String questionId;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = QuizmoColors.of(context);

    final awards = game.scores.pointsByPlayer(questionId).entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    if (awards.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Wrap(
        spacing: 16,
        runSpacing: 12,
        children: [
          for (final award in awards.take(6))
            _Pill(
              label:
                  '${award.value > 0 ? '+' : ''}${award.value}  '
                  '${game.players[award.key]?.name ?? 'Player'}',
              color: award.value > 0
                  ? colors.successContainer
                  : scheme.errorContainer,
              foreground: award.value > 0
                  ? colors.onSuccessContainer
                  : scheme.onErrorContainer,
              dotColor: award.value > 0 ? colors.success : scheme.error,
            ),
        ],
      ),
    );
  }
}

// -------------------------------------------------------------- standings ---

class _StandingsPanel extends StatelessWidget {
  const _StandingsPanel({required this.game, this.maxEntries = 8});

  final GameState game;
  final int maxEntries;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (game.resultsHidden) {
      return _TvPanel(
        child: Center(
          child: Text(
            context.tr('Punktestand bis zum Quizende verborgen.'),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 32),
          ),
        ),
      );
    }
    final standings = buildTvStandings(game, maxEntries: maxEntries);

    return _TvPanel(
      padding: QuizmoSpace.xxl,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.leaderboard, size: 40, color: scheme.primary),
              const SizedBox(width: QuizmoSpace.lg),
              Text(
                game.poker == null
                    ? context.tr("Standings")
                    : context.tr("Pokerchips"),
                style: theme.textTheme.headlineMedium?.copyWith(fontSize: 40),
              ),
            ],
          ),
          const SizedBox(height: QuizmoSpace.xl),
          Expanded(
            child: standings.entries.isEmpty
                ? Center(
                    child: Text(
                      game.mode is TeamMode
                          ? context.tr("No teams yet")
                          : context.tr("No players yet"),
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontSize: 32,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  )
                : FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.topCenter,
                    child: SizedBox(
                      width: 556,
                      child: Column(
                        children: [
                          _StandingsList(entries: standings.entries),
                          if (standings.hiddenCount > 0)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text(
                                context.tr("+{0} more", [
                                  standings.hiddenCount,
                                ]),
                                style: theme.textTheme.bodyLarge?.copyWith(
                                  fontSize: 28,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// The rows of the standings. A row that changes its rank moves to its new
/// place instead of jumping there.
class _StandingsList extends StatelessWidget {
  const _StandingsList({required this.entries});

  final List<TvStanding> entries;

  static List<String> _details(BuildContext context, TvStanding entry) => [
    // First, so that a narrow row never cuts off the number of the question;
    // "practice only" would say the same again.
    ?eliminatedAtLabel(context.tr, entry.eliminatedAt),
    if (entry.eliminatedAt == null || entry.stake is! StakePractice)
      ?stakeLabel(context.tr, entry.stake),
    if (entry.lives case final lives?) context.tr('{0} ♥ Leben', [lives]),
    ?entry.subtitle,
  ];

  @override
  Widget build(BuildContext context) {
    final details = [for (final entry in entries) _details(context, entry)];
    // One height for all rows, so places are equal steps.
    final rowHeight = details.any((lines) => lines.isNotEmpty) ? 92.0 : 80.0;
    final pitch = rowHeight + QuizmoSpace.md;
    return SizedBox(
      height: entries.length * pitch,
      child: Stack(
        children: [
          for (final (index, entry) in entries.indexed)
            AnimatedPositioned(
              key: ValueKey(entry.id ?? entry.label),
              duration: QuizmoMotion.of(
                context,
                const Duration(milliseconds: 600),
              ),
              curve: QuizmoMotion.move,
              top: index * pitch,
              left: 0,
              right: 0,
              height: rowHeight,
              child: _StandingRow(entry: entry, details: details[index]),
            ),
        ],
      ),
    );
  }
}

class _StandingRow extends StatelessWidget {
  const _StandingRow({required this.entry, required this.details});

  final TvStanding entry;
  final List<String> details;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // Nobody leads before the first points are booked.
    final leads = entry.rank == 1 && entry.points > 0;
    final team = entry.colorValue == null
        ? null
        : paintedTeamColor(context, entry.colorValue!);

    return Opacity(
      opacity: entry.isOnline ? 1 : 0.5,
      child: AnimatedContainer(
        duration: QuizmoMotion.of(context, QuizmoMotion.slow),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(QuizmoRadius.lg),
          border: Border.all(
            color: leads ? scheme.tertiary : scheme.outlineVariant,
            width: leads ? 3 : 1.5,
          ),
        ),
        // First place stands in the spotlight.
        child: Spotlight(
          lit: leads,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: QuizmoSpace.lg),
            child: Row(
              children: [
                // The rank sits on the team colour, so place and team are
                // read in one glance.
                Container(
                  width: 56,
                  height: 56,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: team ?? scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(QuizmoRadius.md),
                  ),
                  child: Text(
                    '${entry.rank}',
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontSize: 32,
                      color: team == null
                          ? scheme.onSurfaceVariant
                          : _onFill(team),
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const SizedBox(width: QuizmoSpace.lg),
                PlayerAvatar(entry.id, size: 48, gap: QuizmoSpace.md),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              entry.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontSize: 34,
                                fontWeight: FontWeight.w700,
                                height: 1.2,
                              ),
                            ),
                          ),
                          if (!entry.isOnline) ...[
                            const SizedBox(width: QuizmoSpace.sm),
                            Icon(
                              Icons.wifi_off,
                              size: 28,
                              color: scheme.onSurfaceVariant,
                            ),
                          ],
                        ],
                      ),
                      if (details.isNotEmpty)
                        Text(
                          details.join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontSize: 22,
                            height: 1.25,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: QuizmoSpace.md),
                AnimatedScoreValue(
                  points: entry.points,
                  color: scheme.onSurface,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Black or white, whichever reads better on [fill] (team colours).
Color _onFill(Color fill) =>
    fill.computeLuminance() > 0.179 ? Colors.black : Colors.white;

/// Lets [child] arrive once, like a name dropped onto the bill: it falls
/// into place and then stands still. Without motion ("reduce motion") it is
/// simply there.
class _Entrance extends StatefulWidget {
  const _Entrance({required this.child, super.key});

  final Widget child;

  @override
  State<_Entrance> createState() => _EntranceState();
}

class _EntranceState extends State<_Entrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: QuizmoMotion.slow,
  );
  late final Animation<double> _curve = CurvedAnimation(
    parent: _controller,
    curve: QuizmoMotion.enter,
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (QuizmoMotion.reduced(context)) {
      _controller.value = 1;
    } else {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _curve,
    child: SlideTransition(
      position: Tween<Offset>(
        begin: const Offset(0, -0.9),
        end: Offset.zero,
      ).animate(_curve),
      child: widget.child,
    ),
  );
}
