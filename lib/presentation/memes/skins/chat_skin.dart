/// The group chat: memes arrive as chat bubbles, the players are a row of
/// avatars that tick off, reactions float up the screen when somebody votes
/// and the winner collects a whole stream of them.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/models/models.dart';
import '../../common/quizmo_theme.dart';
import '../meme_skin.dart';

const List<Color> _reactions = [
  Color(0xFFFF5C7A),
  Color(0xFFFFC53D),
  Color(0xFF4CC9F0),
  Color(0xFF3DDC97),
];

/// The group chat style.
final class ChatSkin extends MemeSkin {
  const ChatSkin();

  @override
  LookStyle get style => LookStyle.chat;
  @override
  String get label => 'Gruppenchat';
  @override
  IconData get icon => Icons.forum_outlined;

  @override
  ColorScheme scheme(Brightness brightness) => brightness == Brightness.dark
      ? memeScheme(
          brightness: brightness,
          surface: const Color(0xFF0E1319),
          ladder: const [
            Color(0xFF090D12),
            Color(0xFF161D26),
            Color(0xFF1B2430),
            Color(0xFF212C3A),
            Color(0xFF2A3747),
          ],
          ink: const Color(0xFFEEF3F8),
          quiet: const Color(0xFF9FAEBF),
          line: const Color(0xFF6C7C8F),
          faintLine: const Color(0xFF2A3747),
          primary: const Color(0xFF3DDC97),
          onPrimary: const Color(0xFF03281A),
          primaryContainer: const Color(0xFF0F4632),
          onPrimaryContainer: const Color(0xFFC5F7E0),
        )
      : memeScheme(
          brightness: brightness,
          surface: const Color(0xFFEDF1F5),
          ladder: const [
            Color(0xFFFFFFFF),
            Color(0xFFFFFFFF),
            Color(0xFFF3F6F9),
            Color(0xFFE6EBF1),
            Color(0xFFDAE1E9),
          ],
          ink: const Color(0xFF10161D),
          quiet: const Color(0xFF4D5B6B),
          line: const Color(0xFF75859A),
          faintLine: const Color(0xFFD3DBE5),
          primary: const Color(0xFF08704A),
          onPrimary: const Color(0xFFFFFFFF),
          primaryContainer: const Color(0xFFCBF3E0),
          onPrimaryContainer: const Color(0xFF00301D),
        );

  @override
  ThemeData finish(ThemeData theme) {
    final round = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(QuizmoRadius.xl),
    );
    return theme.copyWith(
      cardTheme: theme.cardTheme.copyWith(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: theme.filledButtonTheme.style?.copyWith(
          shape: WidgetStatePropertyAll(round),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: theme.outlinedButtonTheme.style?.copyWith(
          shape: WidgetStatePropertyAll(round),
        ),
      ),
    );
  }

  @override
  Widget frame(
    BuildContext context,
    Widget child, {
    int seed = 0,
    bool highlight = false,
    double scale = 1,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final big = Radius.circular(20 * scale);
    final inner = Radius.circular(15 * scale);
    // The tail of the bubble: one tight corner at the bottom start.
    return Stack(
      clipBehavior: Clip.none,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: highlight ? scheme.primary : scheme.surfaceContainerHighest,
            borderRadius: BorderRadiusDirectional.only(
              topStart: big,
              topEnd: big,
              bottomEnd: big,
              bottomStart: Radius.circular(5 * scale),
            ),
          ),
          child: Padding(
            padding: EdgeInsets.all(5 * scale),
            child: ClipRRect(
              borderRadius: BorderRadiusDirectional.only(
                topStart: inner,
                topEnd: inner,
                bottomEnd: inner,
                bottomStart: Radius.circular(2 * scale),
              ),
              child: child,
            ),
          ),
        ),
        if (highlight)
          // The reactions everybody left on the best meme.
          PositionedDirectional(
            bottom: -12 * scale,
            end: 12 * scale,
            child: ExcludeSemantics(
              child: Container(
                padding: EdgeInsets.symmetric(
                  horizontal: 9 * scale,
                  vertical: 4 * scale,
                ),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(QuizmoRadius.pill),
                  border: Border.all(color: scheme.surface, width: 2 * scale),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.emoji_events,
                      size: 16 * scale,
                      color: _reactions[1],
                    ),
                    SizedBox(width: 3 * scale),
                    Icon(
                      Icons.favorite,
                      size: 16 * scale,
                      color: _reactions[0],
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget clock(
    BuildContext context, {
    required int seconds,
    required int total,
    required bool urgent,
    double scale = 1,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final ink = urgent ? scheme.error : scheme.primary;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: 14 * scale,
        vertical: 8 * scale,
      ),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(QuizmoRadius.pill),
      ),
      child: Row(
        children: [
          ExcludeSemantics(
            child: Icon(Icons.schedule, size: 18 * scale, color: ink),
          ),
          SizedBox(width: 10 * scale),
          Expanded(
            child: total > 0
                ? ExcludeSemantics(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(QuizmoRadius.pill),
                      child: LinearProgressIndicator(
                        value: (seconds / total).clamp(0.0, 1.0),
                        minHeight: 6 * scale,
                        color: ink,
                        backgroundColor: scheme.surfaceContainerLowest,
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          SizedBox(width: 10 * scale),
          MemeClockTime(seconds: seconds, urgent: urgent, scale: scale),
        ],
      ),
    );
  }

  @override
  Widget progress(
    BuildContext context, {
    required int done,
    required int total,
    double scale = 1,
  }) {
    final scheme = Theme.of(context).colorScheme;
    // Avatars: ticks for everybody who sent, dots for those still typing.
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8 * scale,
      runSpacing: 8 * scale,
      children: [
        for (var index = 0; index < total; index++)
          AnimatedContainer(
            duration: QuizmoMotion.of(context, QuizmoMotion.base),
            curve: Curves.easeOutBack,
            width: 30 * scale,
            height: 30 * scale,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: index < done
                  ? scheme.primary
                  : scheme.surfaceContainerHighest,
              shape: BoxShape.circle,
            ),
            child: Icon(
              index < done ? Icons.done_all : Icons.more_horiz,
              size: 18 * scale,
              color: index < done ? scheme.onPrimary : scheme.onSurfaceVariant,
            ),
          ),
      ],
    );
  }

  @override
  Duration get enterDuration => const Duration(milliseconds: 380);

  @override
  Widget enter(BuildContext context, double t, Widget child) {
    // A new message: grows out of the corner where the tail is.
    final pop = Curves.easeOutBack.transform(t);
    return Opacity(
      opacity: memePart(t, 0, 0.4),
      child: Transform.translate(
        offset: Offset(0, 26 * (1 - Curves.easeOutCubic.transform(t))),
        child: Transform.scale(
          scale: 0.86 + 0.14 * pop,
          alignment: AlignmentDirectional.bottomStart.resolve(
            Directionality.of(context),
          ),
          child: child,
        ),
      ),
    );
  }

  @override
  Duration fxDuration(MemeFxKind kind) => kind == MemeFxKind.winner
      ? const Duration(milliseconds: 2200)
      : const Duration(milliseconds: 1400);

  @override
  void paintFx(
    Canvas canvas,
    Size size, {
    required double t,
    required MemeFxKind kind,
    required ColorScheme scheme,
    required int seed,
  }) {
    // Reactions rise from the lower edge, sway and fade on the way up.
    final win = kind == MemeFxKind.winner;
    final count = win ? 22 : 7;
    final spread = win ? 0.5 : 0.25;
    for (var index = 0; index < count; index++) {
      final start = memeNoise(seed + index, 2) * spread;
      final rise = memePart(t, start, start + 0.5, Curves.easeOutCubic);
      if (rise <= 0) continue;
      final lane = win
          ? memeNoise(seed + index, 3)
          : 0.62 + memeNoise(seed + index, 3) * 0.34;
      final at = Offset(
        lane * size.width + math.sin(rise * 5 + index) * 12,
        size.height * (1 - rise * (0.55 + memeNoise(seed + index, 4) * 0.4)),
      );
      final radius =
          (size.shortestSide * 0.045).clamp(9.0, 30.0) *
          (0.6 + 0.4 * memePart(rise, 0, 0.3, Curves.easeOutBack));
      final paint = Paint()
        ..color = _reactions[(seed + index) % _reactions.length].withValues(
          alpha: 1 - memePart(rise, 0.6, 1),
        );
      canvas.drawPath(
        index.isEven
            ? memeHeart(at, radius)
            : memeStar(at, radius * 1.15, rise),
        paint,
      );
    }
  }
}
