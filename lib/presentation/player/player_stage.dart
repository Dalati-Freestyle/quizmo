/// The TV view on the player's own screen, beside the own controls: for a
/// round where everybody sits at a computer and nobody sees a TV.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/net/quiz_client.dart';
import '../../core/sync/clock.dart';
import '../common/adaptive_layout.dart';
import '../common/media_volume.dart';
import '../common/quizmo_theme.dart';
import '../common/scoreboard_view.dart';
import '../l10n/app_localizations.dart';
import '../settings/stage_settings.dart';
import '../spectator/spectator_session_cubit.dart';
import '../spectator/tv_page.dart';
import 'player_session_cubit.dart';

/// Whether [size] has room for the stage and the controls beside it: a
/// laptop or a larger window, never a phone.
bool stageFits(Size size) => size.width >= 1080 && size.height >= 500;

/// The stage and the controls of the player side by side.
class StagedLayout extends StatelessWidget {
  /// Creates the page.
  const StagedLayout({
    required this.stage,
    required this.controls,
    this.footer,
    super.key,
  });

  /// The large side: [PlayerStage], or controls that need the room (a map,
  /// a picture).
  final Widget stage;

  /// The narrow side, as on a phone.
  final Widget controls;

  /// Below [controls]: reactions and chat.
  final Widget? footer;

  /// Width of the controls on a page of [width].
  static double sideWidth(double width) =>
      (width * 0.28).clamp(380.0, 480.0).toDouble();

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final side = sideWidth(constraints.maxWidth);
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            // A map or a picture measures itself by the room on this side.
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(
                size: Size(constraints.maxWidth - side, constraints.maxHeight),
              ),
              child: stage,
            ),
          ),
          SizedBox(
            key: const ValueKey('stage-controls'),
            width: side,
            // The views on this side lay themselves out like on a phone of
            // this width, not like in the wide window around them.
            child: MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(size: Size(side, constraints.maxHeight)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: controls),
                  ?footer,
                ],
              ),
            ),
          ),
        ],
      );
    },
  );
}

/// The stage of the TV, built from the snapshot of this player and as large
/// as the room allows. It plays like a TV: audio and video start when the
/// host starts them.
class PlayerStage extends StatelessWidget {
  /// Creates the stage for [state], which has a game.
  const PlayerStage({required this.state, this.onPickQuestion, super.key});

  /// The player session.
  final PlayerSessionState state;

  /// Picks a field of the Jeopardy board on stage; `null` while this player
  /// may not.
  final ValueChanged<String>? onPickQuestion;

  /// The volume of the TV view. It outlives the stage, which leaves the page
  /// for a map or a picture: whoever muted it does not hear the next song.
  static final MediaVolume _volume = () {
    final volume = MediaVolume(store: MediaVolumeStore());
    unawaited(volume.load());
    return volume;
  }();

  @override
  Widget build(BuildContext context) {
    final game = state.game!;
    final hostNow = context.read<PlayerSessionCubit>().hostNowMicros;
    final canvas = TvStageView.canvasFor(game);
    return Padding(
      padding: const EdgeInsets.all(QuizmoSpace.lg),
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        label: context.tr('TV-Ansicht'),
        // Clocks and effects on the stage do not repaint the controls.
        child: RepaintBoundary(
          child: MediaVolumeScope(
            volume: _volume,
            child: MediaQuery(
              // Device text scaling would break the canvas, as on the TV.
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.noScaling),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  // The canvas has the shape of the window: nothing is
                  // letterboxed, and texts are as large as possible.
                  final scale = math.min(
                    constraints.maxWidth / canvas.width,
                    constraints.maxHeight / canvas.height,
                  );
                  return FittedBox(
                    child: SizedBox(
                      key: const ValueKey('player-stage'),
                      width: constraints.maxWidth / scale,
                      height: constraints.maxHeight / scale,
                      child: TvStageView(
                        onPickQuestion: onPickQuestion,
                        state: SpectatorSessionState(
                          status: state.isConnected
                              ? QuizClientStatus.connected
                              : QuizClientStatus.reconnecting,
                          serverName: state.serverName,
                          game: game,
                          // The clock of the player runs with the host's; the
                          // stage counts from the time of the snapshot.
                          snapshotReceivedAt: steadyNow().subtract(
                            Duration(
                              microseconds: hostNow() - game.hostTimeMicros,
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The standings below the controls; nothing before the first points.
class StageStandings extends StatelessWidget {
  /// Creates the card for [state].
  const StageStandings({required this.state, super.key});

  /// The player session.
  final PlayerSessionState state;

  @override
  Widget build(BuildContext context) {
    final game = state.game;
    if (game == null || !game.isStarted) return const SizedBox.shrink();
    return Padding(
      key: const ValueKey('stage-standings'),
      padding: const EdgeInsets.only(top: QuizmoSpace.xl),
      child: PanelCard(
        title: context.tr(game.poker == null ? 'Standings' : 'Pokerchips'),
        icon: Icons.leaderboard_outlined,
        child: game.resultsHidden
            ? Text(context.tr('Punktestand bis zum Quizende verborgen.'))
            : ScoreboardView(game: game, highlightPlayerId: state.playerId),
      ),
    );
  }
}

/// Shows or hides the TV view on this device; nothing where it would not
/// fit.
class StageToggleButton extends StatelessWidget {
  /// Creates the button.
  const StageToggleButton({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: StageSettings.instance.choice,
    builder: (context, _) {
      final visible = StageSettings.instance.visible;
      return IconButton(
        key: const ValueKey('stage-toggle'),
        tooltip: context.tr(
          visible ? 'TV-Ansicht ausblenden' : 'TV-Ansicht anzeigen',
        ),
        isSelected: visible,
        icon: const Icon(Icons.tv_off_outlined),
        selectedIcon: const Icon(Icons.tv),
        onPressed: () => unawaited(StageSettings.instance.save(!visible)),
      );
    },
  );
}
