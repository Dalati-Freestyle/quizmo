/// The TV picture at its fixed 1920×1080 size, scaled to the space it gets.
library;

import 'package:flutter/material.dart';

import '../../core/models/models.dart';
import '../../core/net/quiz_client.dart';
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
  Widget build(BuildContext context) => QuizDesignTheme(
    design: game.design,
    memeStyle: game.meme?.style,
    child: Builder(builder: _canvas),
  );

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
                snapshotReceivedAt: DateTime.now(),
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
