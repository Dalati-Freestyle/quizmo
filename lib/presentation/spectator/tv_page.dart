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
import '../common/creative_gallery.dart';
import '../common/pin_picture.dart';
import 'tv_category_stage.dart';
import 'tv_social.dart';
import 'tv_prompt.dart';
import '../common/question_media_view.dart';
import '../common/quizmo_logo.dart';
import '../common/quiz_design_theme.dart';
import '../memes/meme_tv_stage.dart';
import '../common/question_result_view.dart';

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../settings/settings_page.dart';

import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../backend/server_launcher.dart' show defaultServerPort;
import '../../core/models/models.dart';
import '../../core/sync/clock.dart';
import '../../core/net/session_uri.dart';
import '../common/jeopardy_board_view.dart';
import 'spectator_session_cubit.dart';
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
    super.key,
  });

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
  });

  final MediaVolumeStore? volumeStore;
  final Uri? joinUri;
  final Brightness initialBrightness;

  @override
  State<_TvView> createState() => _TvViewState();
}

class _TvViewState extends State<_TvView> {
  late Brightness _brightness = widget.initialBrightness;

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
        _brightness = _brightness == Brightness.dark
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
      BlocSelector<SpectatorSessionCubit, SpectatorSessionState, QuizDesign>(
        selector: (state) => state.game?.design ?? QuizDesign.none,
        builder: _themed,
      );

  Widget _themed(BuildContext context, QuizDesign design) {
    // The quiz design (#97) colours the whole screen, also outside the
    // canvas.
    final theme = designedTheme(design, _brightness);
    final scheme = theme.colorScheme;

    return Theme(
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
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        scheme.surface,
                        Color.alphaBlend(
                          scheme.primary.withValues(alpha: 0.16),
                          scheme.surface,
                        ),
                      ],
                    ),
                  ),
                ),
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
              const Positioned(
                top: 12,
                left: 12,
                child: SafeArea(child: SettingsButton(hostSettings: false)),
              ),
              BlocBuilder<SpectatorSessionCubit, SpectatorSessionState>(
                builder: (context, state) => state.isConnected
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
  Widget build(BuildContext context) => QuizDesignTheme(
    design: state.game?.design ?? QuizDesign.none,
    child: Builder(
      builder: (context) => HostClock(
        nowMicros: _hostNow,
        child: _stack(context, Theme.of(context).colorScheme),
      ),
    ),
  );

  int _hostNow() => state.hostNowMicros(DateTime.now());

  Widget _stack(BuildContext context, ColorScheme scheme) {
    return Stack(
      children: [
        // Jumps of the host in a medium; still pictures never follow.
        MediaSeekCommand(
          seek: state.game?.tvMediaSeek,
          child: _content(context),
        ),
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
                  color: scheme.tertiaryContainer,
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.check_circle,
                      size: 44,
                      color: scheme.onTertiaryContainer,
                    ),
                    const SizedBox(width: 16),
                    Text(
                      context.tr('Technikcheck: Dieser TV ist verbunden.'),
                      style: TextStyle(
                        fontSize: 34,
                        fontWeight: FontWeight.w700,
                        color: scheme.onTertiaryContainer,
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
                : game.isFinished && game.protocol != null
                ? TvFinalStage(
                    protocol: game.protocol!,
                    review: game.showFinalReview
                        ? _TvPanel(
                            child: _FinalReviewStage(
                              key: ValueKey(
                                game.roundHistory.first.startedAtHostMicros,
                              ),
                              game: game,
                              state: state,
                            ),
                          )
                        : null,
                  )
                : Row(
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
                          final wifi when _JoinColumn.isJeopardyOpening(game) =>
                            _JoinColumn(
                              wifi: wifi,
                              joinUri: joinUri,
                              game: game,
                            ),
                          final wifi? when !_LobbyStage.isPregame(game) =>
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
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
            style: theme.textTheme.displaySmall?.copyWith(
              fontSize: 48,
              fontWeight: FontWeight.w800,
              letterSpacing: -1,
            ),
          ),
          if (state.serverName case final name?) ...[
            const SizedBox(width: 20),
            Text(
              name,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontSize: 28,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
          const Spacer(),
          if (state.game?.recoveryPaused == true) ...[
            _Pill(
              label: context.tr('Recovery paused'),
              color: scheme.tertiaryContainer,
            ),
            const SizedBox(width: 16),
          ],
          if (mode != null) ...[
            _Pill(label: mode, color: scheme.secondaryContainer),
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
    final (label, color) = state.isConnected
        ? (context.tr("LIVE"), Colors.green)
        : (
            state.reconnectAttempt == 0
                ? context.tr("CONNECTING")
                : context.tr("RECONNECTING"),
            scheme.tertiary,
          );
    return _Pill(
      label: label,
      color: color.withValues(alpha: 0.22),
      dotColor: color,
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.color, this.dotColor});

  final String label;
  final Color color;
  final Color? dotColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(40),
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
            const SizedBox(width: 12),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleLarge?.copyWith(
                fontSize: 26,
                fontWeight: FontWeight.w700,
                letterSpacing: 1,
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
  const _TvPanel({required this.child, this.padding = 48});

  final Widget child;
  final double padding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: EdgeInsets.all(padding),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(36),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: child,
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
                color: hasFailed ? scheme.tertiary : scheme.primary,
              ),
            ),
            const SizedBox(height: 40),
            Text(
              hasFailed
                  ? context.tr("Host not reachable — retrying…")
                  : context.tr("Connecting to the quiz…"),
              style: theme.textTheme.displaySmall?.copyWith(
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
  });

  final GameState game;
  final SpectatorSessionState state;
  final Uri? joinUri;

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
    return _TvPanel(
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 350),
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
    super.key,
  });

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
                style: theme.textTheme.displaySmall?.copyWith(
                  fontSize: 48,
                  fontWeight: FontWeight.w800,
                ),
              )
            else if (tvInstruction(context.tr, game) case final instruction?)
              _Pill(
                label: instruction.text,
                color: Color(picker?.colorValue ?? 0xff1565c0)
                    .withValues(alpha: 0.35),
                dotColor: Color(picker?.colorValue ?? 0xff1565c0),
              ),
            if (isOpening && joinUri != null)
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
              fontWeight: FontWeight.w900,
              color: scheme.tertiary,
            ),
          ),
          const SizedBox(height: 24),
          if (category != null)
            _Pill(label: category, color: scheme.tertiaryContainer),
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
      borderRadius: BorderRadius.circular(24),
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
            children: [
              if (game.design.logo != null) ...[
                DesignLogo(design: game.design, height: 180),
                const SizedBox(height: 32),
              ],
              Text(
                hasPlayed
                    ? context.tr("Next question coming up…")
                    : context.tr("Get ready to play!"),
                textAlign: TextAlign.center,
                style: theme.textTheme.displaySmall?.copyWith(
                  fontSize: 64,
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (isPregame(game))
                const SizedBox(
                  width: 900,
                  child: MediaPreloadView(large: true),
                ),
              const SizedBox(height: 40),
              if (wifi case final wifi? when isPregame(game))
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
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
                      )
                    else
                      const _NoServerYet(),
                  ],
                )
              else if (joinUri == null)
                const _NoServerYet()
              else
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    // Always dark-on-white, whatever the theme: scanners need contrast.
                    Container(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(24),
                      ),
                      padding: const EdgeInsets.all(20),
                      child: QrImageView(
                        data: joinUri!.toString(),
                        size: 300,
                        padding: EdgeInsets.zero,
                        backgroundColor: Colors.white,
                        errorCorrectionLevel: QrErrorCorrectLevel.M,
                        semanticsLabel: context.tr("QR code to join at {0}", [
                          joinUri!,
                        ]),
                      ),
                    ),
                    const SizedBox(width: 56),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            context.tr("Scan to join with your phone"),
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontSize: 30,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            context.tr("or open"),
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontSize: 30,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            joinUri!.authority,
                            style: theme.textTheme.displaySmall?.copyWith(
                              fontSize: 64,
                              fontWeight: FontWeight.w800,
                              color: scheme.primary,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              const SizedBox(height: 40),
              Text(
                online.isEmpty
                    ? context.tr("Waiting for the first player…")
                    : context.tr("{0} {1} online", [
                        online.length,
                        online.length == 1
                            ? context.tr("player")
                            : context.tr("players"),
                      ]),
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontSize: 34,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 20),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 16,
                runSpacing: 16,
                children: [
                  for (final player in online.take(maxChips))
                    _Pill(label: player.name, color: scheme.primaryContainer),
                  if (online.length > maxChips)
                    _Pill(
                      label: '+${online.length - maxChips}',
                      color: scheme.surfaceContainerHighest,
                    ),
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
      color: Colors.white,
      borderRadius: BorderRadius.circular(size / 14),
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
  });

  /// Step number; `null` hides the badge (only one step shown).
  final int? step;
  final String title;
  final String data;
  final String semanticsLabel;
  final String caption;
  final String? detail;
  final double qrSize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return SizedBox(
      width: 440,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (step case final step?) ...[
                CircleAvatar(
                  radius: 24,
                  backgroundColor: scheme.primary,
                  child: Text(
                    '$step',
                    style: TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w800,
                      color: scheme.onPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 16),
              ],
              Flexible(
                child: Text(
                  title,
                  maxLines: 2,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontSize: 30,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          _TvQrCode(data: data, size: qrSize, semanticsLabel: semanticsLabel),
          const SizedBox(height: 16),
          Text(
            caption,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.headlineMedium?.copyWith(
              fontSize: 40,
              fontWeight: FontWeight.w800,
              color: scheme.primary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if (detail case final detail?)
            Text(
              detail,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleLarge?.copyWith(
                fontSize: 26,
                color: scheme.onSurfaceVariant,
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
            if (joinUri case final joinUri?)
              _QrStep(
                step: wifi == null ? null : 2,
                title: context.tr('Scan to join with your phone'),
                data: joinUri.toString(),
                semanticsLabel: context.tr('QR code to join at {0}', [joinUri]),
                caption: joinUri.authority,
                qrSize: wifi == null ? 300 : 200,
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
              style: theme.textTheme.headlineSmall?.copyWith(
                fontSize: 30,
                fontWeight: FontWeight.w600,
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
                      style: theme.textTheme.titleLarge?.copyWith(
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
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontSize: 30,
                    fontWeight: FontWeight.w800,
                  ),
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
    // Next to media only what has something to read: options, items, who
    // buzzed, the solution.
    final listsAnswers =
        isRevealed ||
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
                    ),
                  if (boardCategory ?? question.category case final category?)
                    _Pill(label: category, color: scheme.tertiaryContainer),
                  if (!isRevealed)
                    if (hintStatusText(context, game) case final hints?)
                      _Pill(label: hints, color: scheme.secondaryContainer),
                  if (jeopardy != null && jeopardy.hasActiveQuestion) ...[
                    _Pill(
                      label: context.tr("{0} pts", [jeopardy.activePoints]),
                      color: scheme.primaryContainer,
                    ),
                    if (jeopardy.activeIsDailyDouble)
                      _Pill(
                        label: context.tr("DAILY DOUBLE"),
                        color: scheme.tertiary.withValues(alpha: 0.4),
                        dotColor: scheme.tertiary,
                      ),
                  ] else
                    _Pill(
                      label: context.tr(question.kindLabel),
                      color: scheme.secondaryContainer,
                    ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            _RoundStatusPill(status: round.status),
          ],
        ),
        SizedBox(height: hasMedia ? 16 : 32),
        TvPrompt(
          key: const ValueKey('tv-prompt'),
          prompt: question.prompt,
          // Media are the centre of attention.
          lines: hasMedia ? 3 : 6,
          style: theme.textTheme.displaySmall?.copyWith(
            fontSize: math.min(
              // The visible text decides, not the Markdown characters.
              _promptSize(markdownToPlain(question.prompt).length),
              hasMedia ? 48 : double.infinity,
            ),
            fontWeight: FontWeight.w800,
            height: 1.15,
          ),
        ),
        SizedBox(height: hasMedia ? 8 : 16),
        TvInstructionLine(
          game: game,
          color: jeopardy?.hasActiveQuestion == true && picker != null
              ? Color(picker.colorValue)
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
              ? _CountdownBar(state: state, limit: question.timeLimit)
              : null,
        ),
        SizedBox(height: hasMedia ? 8 : 28),
        if (round.answerDeadlineMicros case final deadline?)
          AnswerCountdownBanner(
            deadlineMicros: deadline,
            hostNowMicros: () => state.hostNowMicros(DateTime.now()),
            fontSize: 26,
          ),
        if (!isRevealed && game.onTurnAnswers.isNotEmpty) ...[
          _OnTurnAnswerBanner(
            game: game,
            question: question,
            name: pickerName,
            color: Color(picker?.colorValue ?? 0xff1565c0),
          ),
          const SizedBox(height: 20),
        ],
        if (!isRevealed && round.shownHints.isNotEmpty) ...[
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
                          chosenColor: Color(picker?.colorValue ?? 0xff1565c0),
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
  const _FitDown({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.topLeft,
      child: SizedBox(width: constraints.maxWidth, child: child),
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
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
      decoration: BoxDecoration(
        color: scheme.secondaryContainer.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, hint) in shown.indexed.skip(first))
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.lightbulb, size: 30, color: scheme.primary),
                const SizedBox(width: 14),
                Expanded(
                  child: QuizMarkdown(
                    isBlankMarkdown(hint.text)
                        ? hintTitle(context, game, index)
                        : '${hintTitle(context, game, index)}: ${hint.text}',
                    // Only the newest hint gets room for a second line.
                    maxLines: index == shown.length - 1 ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontSize: 28,
                      fontWeight: index == shown.length - 1
                          ? FontWeight.w800
                          : FontWeight.w500,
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
    return switch (status) {
      RoundStatus.idle => const SizedBox.shrink(),
      RoundStatus.acceptingAnswers => _Pill(
        label: context.tr("OPEN"),
        color: Colors.green.withValues(alpha: 0.25),
        dotColor: Colors.green,
      ),
      RoundStatus.locked => _Pill(
        label: context.tr("LOCKED"),
        color: scheme.tertiary.withValues(alpha: 0.25),
        dotColor: scheme.tertiary,
      ),
      RoundStatus.revealed => _Pill(
        label: context.tr("SOLUTION"),
        color: scheme.primary.withValues(alpha: 0.25),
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
    final remaining = widget.state.remainingTime(DateTime.now());
    if (remaining == null) return const SizedBox.shrink();

    final fraction = widget.limit.inMicroseconds == 0
        ? 0.0
        : (remaining.inMicroseconds / widget.limit.inMicroseconds).clamp(
            0.0,
            1.0,
          );
    final isUrgent = remaining <= const Duration(seconds: 5);
    final color = isUrgent ? scheme.error : scheme.primary;

    if (remaining == Duration.zero &&
        widget.state.game?.round.hasSoftTimer == true) {
      return Text(
        context.tr("Zeit abgelaufen · Der Spielleiter beendet die Runde."),
        style: theme.textTheme.titleLarge?.copyWith(fontSize: 24),
      );
    }

    return Row(
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: LinearProgressIndicator(
              value: fraction,
              minHeight: 20,
              color: color,
              backgroundColor: scheme.surfaceContainerHighest,
            ),
          ),
        ),
        const SizedBox(width: 28),
        SizedBox(
          width: 130,
          child: Text(
            remaining == Duration.zero
                ? context.tr("Time's up")
                : '${(remaining.inMilliseconds / 1000).ceil()} s',
            textAlign: TextAlign.end,
            style: theme.textTheme.displaySmall?.copyWith(
              fontSize: remaining == Duration.zero ? 30 : 52,
              fontWeight: FontWeight.w800,
              color: color,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

// ------------------------------------------------------- multiple choice ---

class _ChoiceBoard extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final round = game.round;
    final isRevealed = round.status == RoundStatus.revealed;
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
      children: [
        Expanded(
          child: Column(
            children: [
              for (var row = 0; row < rowCount; row++) ...[
                if (row > 0) SizedBox(height: columns == 1 ? 12 : 24),
                Expanded(
                  child: Row(
                    children: [
                      for (var column = 0; column < columns; column++) ...[
                        if (column > 0) const SizedBox(width: 24),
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
          const SizedBox(height: 24),
          Text(
            answerProgressText(context, game, sentence: true),
            style: theme.textTheme.headlineSmall?.copyWith(
              fontSize: 32,
              color: theme.colorScheme.onSurfaceVariant,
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
    final (background, border, badge) = switch (verdict) {
      _ChoiceVerdict.neutral => (
        scheme.surfaceContainerHighest,
        scheme.outlineVariant,
        scheme.primary,
      ),
      _ChoiceVerdict.correct => (
        Colors.green.withValues(alpha: 0.30),
        Colors.green,
        Colors.green,
      ),
      _ChoiceVerdict.wrong => (
        scheme.surfaceContainerHighest.withValues(alpha: 0.5),
        scheme.outlineVariant.withValues(alpha: 0.4),
        scheme.outline,
      ),
    };

    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      padding: const EdgeInsets.symmetric(horizontal: 32),
      decoration: BoxDecoration(
        color: chosenColor != null && verdict == _ChoiceVerdict.neutral
            ? chosenColor!.withValues(alpha: 0.35)
            : background,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
          color: chosenColor ?? border,
          width: verdict == _ChoiceVerdict.correct || chosenColor != null
              ? 6
              : 2,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 84,
            height: 84,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: badge, shape: BoxShape.circle),
            child: verdict == _ChoiceVerdict.correct
                ? const Icon(Icons.check, size: 56, color: Colors.white)
                : Text(
                    letter,
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontSize: 48,
                      fontWeight: FontWeight.w800,
                      color: scheme.onPrimary,
                    ),
                  ),
          ),
          const SizedBox(width: 28),
          Expanded(
            child: Text(
              label,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.headlineMedium?.copyWith(
                fontSize: 44,
                fontWeight: FontWeight.w700,
                color: verdict == _ChoiceVerdict.wrong
                    ? scheme.onSurface.withValues(alpha: 0.55)
                    : scheme.onSurface,
              ),
            ),
          ),
          if (chosenColor != null)
            Padding(
              padding: const EdgeInsets.only(left: 16),
              child: Icon(Icons.touch_app, size: 56, color: chosenColor),
            ),
          if (votes case final count?)
            Text(
              '×$count',
              style: theme.textTheme.headlineMedium?.copyWith(
                fontSize: 40,
                fontWeight: FontWeight.w700,
                color: scheme.onSurfaceVariant,
              ),
            ),
        ],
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

    if (round.buzzerQueue.isEmpty && !isRevealed) {
      return _PulsingBuzzerHint(
        ready: round.status.acceptsInput && !(game.poker?.betting ?? false),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (round.status == RoundStatus.locked && activeName != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 24),
            child: Text(
              context.tr("{0} is answering…", [activeName]),
              style: theme.textTheme.displaySmall?.copyWith(
                fontSize: 60,
                fontWeight: FontWeight.w800,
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
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
            decoration: BoxDecoration(
              color: Colors.green.withValues(alpha: 0.28),
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: Colors.green, width: 6),
            ),
            child: Row(
              children: [
                const Icon(Icons.check_circle, size: 64, color: Colors.green),
                const SizedBox(width: 24),
                Expanded(
                  child: Text(
                    question.expectedAnswer!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.displaySmall?.copyWith(
                      fontSize: 56,
                      fontWeight: FontWeight.w800,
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
    required this.name,
    required this.gap,
    required this.isActive,
    required this.hasMissed,
  });

  final int index;
  final String name;
  final Duration gap;
  final bool isActive;
  final bool hasMissed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 20),
      decoration: BoxDecoration(
        color: isActive
            ? scheme.tertiaryContainer
            : scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 72,
            child: Text(
              '${index + 1}.',
              style: theme.textTheme.headlineMedium?.copyWith(
                fontSize: 44,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          Expanded(
            child: Text(
              name,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.headlineMedium?.copyWith(
                fontSize: 44,
                fontWeight: FontWeight.w700,
                decoration: hasMissed ? TextDecoration.lineThrough : null,
              ),
            ),
          ),
          Text(
            index == 0
                ? context.tr("FASTEST")
                : '+${formatMicrosAsMillis(gap.inMicroseconds)}',
            style: theme.textTheme.titleLarge?.copyWith(
              fontSize: 30,
              fontWeight: FontWeight.w700,
              color: index == 0 ? Colors.green : scheme.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _PulsingBuzzerHint extends StatefulWidget {
  const _PulsingBuzzerHint({required this.ready});
  final bool ready;

  @override
  State<_PulsingBuzzerHint> createState() => _PulsingBuzzerHintState();
}

class _PulsingBuzzerHintState extends State<_PulsingBuzzerHint>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);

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
              ScaleTransition(
                scale: Tween<double>(begin: 0.9, end: 1.1).animate(
                  CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
                ),
                child: Icon(Icons.bolt, size: 200, color: scheme.tertiary),
              ),
              const SizedBox(height: 16),
              Text(
                context.tr(
                  widget.ready
                      ? "Buzzers are armed!"
                      : "Mach dich bereit zu buzzern!",
                ),
                style: theme.textTheme.displaySmall?.copyWith(
                  fontSize: 64,
                  fontWeight: FontWeight.w800,
                ),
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
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final byPlayer = <String, int>{};
    for (final event in game.scores.history) {
      if (event.questionId != questionId) continue;
      byPlayer[event.playerId] = (byPlayer[event.playerId] ?? 0) + event.points;
    }
    final awards = byPlayer.entries.where((entry) => entry.value != 0).toList()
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
                  ? Colors.green.withValues(alpha: 0.28)
                  : scheme.error.withValues(alpha: 0.28),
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
      padding: 36,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.leaderboard, size: 44, color: scheme.primary),
              const SizedBox(width: 16),
              Text(
                game.poker == null
                    ? context.tr("Standings")
                    : context.tr("Pokerchips"),
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontSize: 44,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          Expanded(
            child: standings.entries.isEmpty
                ? Center(
                    child: Text(
                      game.mode is TeamMode
                          ? context.tr("No teams yet")
                          : context.tr("No players yet"),
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontSize: 32,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  )
                : FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.topCenter,
                    child: SizedBox(
                      width: 548,
                      child: Column(
                        children: [
                          for (final entry in standings.entries)
                            _StandingRow(
                              key: ValueKey(entry.id ?? entry.label),
                              entry: entry,
                            ),
                          if (standings.hiddenCount > 0)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text(
                                context.tr("+{0} more", [
                                  standings.hiddenCount,
                                ]),
                                style: theme.textTheme.titleLarge?.copyWith(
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

class _StandingRow extends StatelessWidget {
  const _StandingRow({required this.entry, super.key});

  final TvStanding entry;

  static const _medals = [
    Color(0xFFFFC107), // gold
    Color(0xFFB0BEC5), // silver
    Color(0xFFCD7F32), // bronze
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final medal = entry.rank <= 3 && entry.points > 0
        ? _medals[entry.rank - 1]
        : null;
    final accent = entry.colorValue == null ? null : Color(entry.colorValue!);

    return Opacity(
      opacity: entry.isOnline ? 1 : 0.5,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest.withValues(alpha: 0.7),
          borderRadius: BorderRadius.circular(20),
          border: accent == null
              ? null
              : Border(left: BorderSide(color: accent, width: 10)),
        ),
        child: Row(
          children: [
            Container(
              width: 56,
              height: 56,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: medal ?? Colors.transparent,
                shape: BoxShape.circle,
              ),
              child: Text(
                '${entry.rank}',
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontSize: 32,
                  fontWeight: FontWeight.w800,
                  color: medal == null ? scheme.onSurfaceVariant : Colors.black,
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontSize: 36,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if ([
                        ?stakeLabel(context.tr, entry.stake),
                        if (entry.lives case final lives?)
                          context.tr('{0} ♥ Leben', [lives]),
                        ?eliminatedAtLabel(context.tr, entry.eliminatedAt),
                        ?entry.subtitle,
                      ]
                      case final details when details.isNotEmpty)
                    Text(
                      details.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontSize: 22,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            AnimatedScoreValue(points: entry.points),
          ],
        ),
      ),
    );
  }
}
