/// The TV picture at its fixed 1920×1080 size, scaled to the space it gets.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../../core/net/quiz_client.dart';
import '../../core/sync/clock.dart';
import '../common/app_look.dart';
import '../common/quizmo_theme.dart';
import '../common/quiz_design_theme.dart';
import 'spectator_session_cubit.dart';
import 'tv_page.dart';

/// Shows [game] (a guest snapshot) exactly as a connected TV does.
class TvCanvas extends StatelessWidget {
  const TvCanvas({
    required this.game,
    this.joinUri,
    this.serverName,
    this.guestWifi,
    this.reactions,
    this.chat = const [],
    super.key,
  });

  /// Live reactions and chat of the preview (#106, #112).
  final Stream<List<Reaction>>? reactions;
  final List<ChatEntry> chat;

  final GameState game;
  final Uri? joinUri;
  final String? serverName;
  final GuestWifi? guestWifi;

  @override
  Widget build(BuildContext context) {
    // As bright as the host wants the TV, whatever this device looks like.
    final brightness = game.tvLight ? Brightness.light : Brightness.dark;
    return AppLook(
      style: LookStyle.circus,
      brightness: brightness,
      vision: game.tvColorVision,
      child: Theme(
        data: buildQuizmoTheme(brightness, vision: game.tvColorVision),
        child: QuizDesignTheme.of(game, child: Builder(builder: _canvas)),
      ),
    );
  }

  Widget _canvas(BuildContext context) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.noScaling),
    // The same light as behind a real TV.
    child: QuizmoBackdrop(
      child: Center(
        child: FittedBox(
          child: SizedBox(
            width: kTvCanvasWidth,
            height: kTvCanvasHeight,
            child: TvScreen(
              state: SpectatorSessionState(
                status: QuizClientStatus.connected,
                serverName: serverName,
                game: game,
                guestWifi: guestWifi,
                snapshotReceivedAt: steadyNow(),
                chat: chat,
              ),
              joinUri: joinUri,
              reactions: reactions,
            ),
          ),
        ),
      ),
    ),
  );
}
