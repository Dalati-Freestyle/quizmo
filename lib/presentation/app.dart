/// Root widget and theming of the Quizmo prototype.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter/foundation.dart';

import '../core/net/session_uri.dart';
import '../core/data/session_recovery.dart';

import '../backend/collab/collab_server_contract.dart';
import '../core/handover/handover_session.dart';
import 'handover/app_links.dart';
import 'settings/internet_host/app_sign_in_links.dart';
import 'handover/handover_receive_page.dart' deferred as handover;
import 'memes/meme_set_sync.dart' deferred as meme_sync;
import 'cohost/cohost_launch.dart';
import 'collab/collab_editor_page.dart' deferred as collab;
import 'cohost/cohost_page.dart' deferred as cohost;
import 'selfpaced/self_paced_page.dart' deferred as selfpaced;
import '../core/net/self_paced_client.dart' show selfPacedRunOf;
import '../core/models/models.dart';
import 'common/app_look.dart';
import 'common/quizmo_theme.dart';
import 'common/role_selection_page.dart';
import 'l10n/app_localizations.dart';
import 'settings/app_look_settings.dart';
import 'settings/buzzer_timing_store.dart';
import 'settings/locale_cubit.dart';
import 'spectator/tv_page.dart';
import 'player/player_page.dart';
import 'player/player_session_store.dart';
import 'quizmaster/recovery/recovery_gate.dart';

/// The application shell.
class QuizmoApp extends StatefulWidget {
  /// Creates the app.
  ///
  /// With [startAsTv] the app skips the role selection and opens the
  /// spectator (TV) screen right away. `main` derives it from the launch URL
  /// (`/tv`), see `isTvLaunchUri`.
  const QuizmoApp({
    this.startAsTv = false,
    this.launchUri,
    this.localeCubit,
    this.recoveryStore,
    super.key,
  });

  final LocaleCubit? localeCubit;
  final SessionRecoveryStore? recoveryStore;

  @override
  State<QuizmoApp> createState() => _QuizmoAppState();

  final Uri? launchUri;

  /// Whether the spectator screen replaces the role selection as home page.
  final bool startAsTv;

  /// Seed colour of the brand, see `common/quizmo_theme.dart`.
  static const Color seedColor = kQuizmoSeed;

  /// Builds the Quizmo theme for [brightness].
  static ThemeData buildTheme(Brightness brightness) =>
      buildQuizmoTheme(brightness);
}

class _QuizmoAppState extends State<QuizmoApp> {
  final _look = AppLookSettings.instance;
  late final LocaleCubit _localeCubit = widget.localeCubit ?? LocaleCubit();

  @override
  void initState() {
    super.initState();
    unawaited(_localeCubit.load());
    unawaited(_look.load());
    // Games and previews read it when they start (#236).
    unawaited(BuzzerTimingStore.instance.load());
    listenForAppLinks(_openAppLink);
    if (!kIsWeb) unawaited(_startMemeSync());
  }

  /// Meme sets that follow the own server do so from the start of the app.
  Future<void> _startMemeSync() async {
    await meme_sync.loadLibrary();
    await meme_sync.MemeSetSync.instance.start();
  }

  final _navigator = GlobalKey<NavigatorState>();

  /// A handover link opened the installed app (#176).
  Future<void> _openAppLink(String text) async {
    // Back from the sign-in at an own server (#229).
    if (AppSignInLinks.take(text)) return;
    final link = parseHandoverLink(text);
    if (link == null) return;
    await handover.loadLibrary();
    await WidgetsBinding.instance.endOfFrame;
    unawaited(
      _navigator.currentState?.push(
        MaterialPageRoute<void>(
          builder: (_) => handover.HandoverReceivePage(link: link),
        ),
      ),
    );
  }

  @override
  void dispose() {
    if (widget.localeCubit == null) unawaited(_localeCubit.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_look.style, _look.brightness, _look.vision]),
    builder: (context, _) {
      final style = _look.style.value;
      final brightness = _look.brightness.value.resolve(
        MediaQuery.maybePlatformBrightnessOf(context) ?? Brightness.dark,
      );
      return AppLook(
        style: style,
        brightness: brightness,
        vision: _look.vision.value,
        child: _app(style, brightness),
      );
    },
  );

  Widget _app(LookStyle style, Brightness brightness) => BlocProvider.value(
    value: _localeCubit,
    child: BlocBuilder<LocaleCubit, LocaleSettingsState>(
      builder: (context, state) => MaterialApp(
        title: 'Quizmo',
        navigatorKey: _navigator,
        debugShowCheckedModeBanner: false,
        locale: state.preference.locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localeListResolutionCallback: AppLocalizations.resolveLocale,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        // Every page and dialog inherits the style of the app (#162). A
        // style with one brightness only brings its own.
        theme: appLookTheme(style, brightness, vision: _look.vision.value),
        themeAnimationStyle: AnimationStyle.noAnimation,
        home: widget.startAsTv
            ? TvPage(launchUri: widget.launchUri)
            : handoverTokenOf(widget.launchUri ?? Uri.base) != null
            // Taking over a quiz in the LAN (#176), loaded only when needed.
            ? FutureBuilder<void>(
                future: handover.loadLibrary(),
                builder: (context, snapshot) =>
                    snapshot.connectionState == ConnectionState.done
                    ? handover.HandoverReceivePage(
                        link: widget.launchUri ?? Uri.base,
                      )
                    : const Scaffold(
                        body: Center(child: CircularProgressIndicator()),
                      ),
              )
            : collabTokenOf(widget.launchUri ?? Uri.base) != null
            // Editing a quiz together (#93), loaded only when asked for.
            ? FutureBuilder<void>(
                future: collab.loadLibrary(),
                builder: (context, snapshot) =>
                    snapshot.connectionState == ConnectionState.done
                    ? collab.CollabEditorPage(
                        launchUri: widget.launchUri ?? Uri.base,
                      )
                    : const Scaffold(
                        body: Center(child: CircularProgressIndicator()),
                      ),
              )
            : selfPacedRunOf(widget.launchUri ?? Uri.base) != null
            // Self-paced play (#113), loaded only when asked for.
            ? FutureBuilder<void>(
                future: selfpaced.loadLibrary(),
                builder: (context, snapshot) =>
                    snapshot.connectionState == ConnectionState.done
                    ? selfpaced.SelfPacedPage(
                        launchUri: widget.launchUri ?? Uri.base,
                      )
                    : const Scaffold(
                        body: Center(child: CircularProgressIndicator()),
                      ),
              )
            : coHostTokenOf(widget.launchUri ?? Uri.base) != null
            // A remote control of the host (#98), loaded only when asked for.
            ? FutureBuilder<void>(
                future: cohost.loadLibrary(),
                builder: (context, snapshot) =>
                    snapshot.connectionState == ConnectionState.done
                    ? cohost.CoHostPage(
                        token: coHostTokenOf(widget.launchUri ?? Uri.base)!,
                        launchUri: widget.launchUri,
                      )
                    : const Scaffold(
                        body: Center(child: CircularProgressIndicator()),
                      ),
              )
            : _SessionHome(
                launchUri: widget.launchUri,
                recoveryStore: widget.recoveryStore,
              ),
      ),
    ),
  );
}

class _SessionHome extends StatefulWidget {
  const _SessionHome({this.launchUri, this.recoveryStore});
  final Uri? launchUri;
  final SessionRecoveryStore? recoveryStore;
  @override
  State<_SessionHome> createState() => _SessionHomeState();
}

class _SessionHomeState extends State<_SessionHome> {
  /// The player went to the main menu (an invitation link or a saved session
  /// opened the player view as the first page).
  bool _menu = false;
  void _openMenu() => setState(() => _menu = true);

  late final Uri? _invitedRoom =
      kIsWeb &&
          (isInternetSession(widget.launchUri ?? Uri.base) ||
              (widget.launchUri ?? Uri.base).queryParameters.containsKey(
                'session',
              ))
      ? sessionUri(widget.launchUri ?? Uri.base)
      : null;
  late final Future<SavedPlayerSession?> _saved = _load();

  /// The game this device was playing, when it still runs. A game that is over
  /// or was left must not open the join form at every start.
  Future<SavedPlayerSession?> _load() async {
    if (_invitedRoom != null) return null;
    try {
      final store = PlayerSessionStore();
      final saved = await store.read();
      if (saved == null || saved.use != SavedSessionUse.playing) return null;
      final game = await askForGame(saved.host);
      if (game.open) return saved;
      if (game.closed) await store.save(saved.usedAs(SavedSessionUse.closed));
      return null;
    } on Object {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<SavedPlayerSession?>(
    future: _saved,
    builder: (context, snapshot) => _invitedRoom != null && !_menu
        ? PlayerPage(initialHostUri: _invitedRoom, onHome: _openMenu)
        : RecoveryGate(
            store: widget.recoveryStore,
            child: snapshot.connectionState != ConnectionState.done
                ? const Scaffold(
                    body: Center(child: CircularProgressIndicator()),
                  )
                : snapshot.data != null && !_menu
                ? PlayerPage(
                    initialHostUri: snapshot.data!.host,
                    restoresSession: true,
                    onHome: _openMenu,
                  )
                : const RoleSelectionPage(),
          ),
  );
}
