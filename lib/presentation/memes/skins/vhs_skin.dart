/// The worn video tape: tracking lines and colour fringes. A meme glitches
/// into place, the clock is the tape counter, votes tear a few lines of
/// noise through the picture and the winner makes the whole tape roll.
library;

import 'package:material_ui/material_ui.dart';

import '../../../core/models/models.dart';
import '../../common/quizmo_theme.dart';
import '../meme_skin.dart';

const Color _tape = Color(0xFFFFE14D);
const Color _rec = Color(0xFFFF4D6D);
const Color _fringeRed = Color(0xFFFF2E63);
const Color _fringeCyan = Color(0xFF21D4FD);

/// The video tape style.
final class VhsSkin extends MemeSkin {
  const VhsSkin();

  @override
  LookStyle get style => LookStyle.vhs;
  @override
  String get label => 'Videokassette';
  @override
  IconData get icon => Icons.videocam_outlined;
  @override
  Brightness? get fixedBrightness => Brightness.dark;

  @override
  ColorScheme scheme(Brightness brightness) => memeScheme(
    brightness: Brightness.dark,
    surface: const Color(0xFF0B0B14),
    ladder: const [
      Color(0xFF050509),
      Color(0xFF12121F),
      Color(0xFF17172A),
      Color(0xFF1F1F38),
      Color(0xFF2A2A4A),
    ],
    ink: const Color(0xFFE9E9F5),
    quiet: const Color(0xFFA3A3C2),
    line: const Color(0xFF5F5F8A),
    faintLine: const Color(0xFF2C2C4D),
    primary: _tape,
    onPrimary: const Color(0xFF1A1600),
    primaryContainer: const Color(0xFF4A4000),
    onPrimaryContainer: const Color(0xFFFFF4B8),
    tertiary: _rec,
    onTertiary: const Color(0xFF2A0010),
    tertiaryContainer: const Color(0xFF5E1230),
    onTertiaryContainer: const Color(0xFFFFD9E2),
  );

  @override
  ThemeData finish(ThemeData theme) {
    final hard = RoundedRectangleBorder(borderRadius: BorderRadius.circular(2));
    return theme.copyWith(
      cardTheme: theme.cardTheme.copyWith(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(3),
          side: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: theme.filledButtonTheme.style?.copyWith(
          shape: WidgetStatePropertyAll(hard),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: theme.outlinedButtonTheme.style?.copyWith(
          shape: WidgetStatePropertyAll(hard),
        ),
      ),
    );
  }

  @override
  Widget backdrop(BuildContext context, Widget child) => RepaintBoundary(
    child: CustomPaint(
      foregroundPainter: _TrackingPainter(
        Theme.of(context).colorScheme.onSurface,
      ),
      child: child,
    ),
  );

  @override
  Widget frame(
    BuildContext context,
    Widget child, {
    int seed = 0,
    bool highlight = false,
    double scale = 1,
  }) {
    Widget osd(IconData icon, Color color) => Icon(
      icon,
      size: 11 * scale,
      color: color,
      shadows: const [Shadow(blurRadius: 3)],
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        // The colours of a worn tape do not sit on top of each other.
        boxShadow: [
          BoxShadow(color: _fringeRed, offset: Offset(-3 * scale, 0)),
          BoxShadow(color: _fringeCyan, offset: Offset(3 * scale, 0)),
        ],
      ),
      child: Stack(
        children: [
          ColoredBox(color: const Color(0xFF050509), child: child),
          // What the recorder writes into the picture.
          PositionedDirectional(
            top: 3 * scale,
            start: 3 * scale,
            child: ExcludeSemantics(
              child: highlight
                  ? osd(Icons.fiber_manual_record, _rec)
                  : osd(Icons.play_arrow, Colors.white),
            ),
          ),
          if (highlight)
            PositionedDirectional(
              top: 3 * scale,
              end: 3 * scale,
              child: ExcludeSemantics(child: osd(Icons.emoji_events, _tape)),
            ),
          if (highlight)
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(color: _rec, width: 2 * scale),
                  ),
                ),
              ),
            ),
        ],
      ),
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
    final ink = urgent ? scheme.error : scheme.onSurface;
    return Row(
      children: [
        ExcludeSemantics(
          child: Icon(Icons.play_arrow, size: 18 * scale, color: ink),
        ),
        SizedBox(width: 6 * scale),
        Expanded(
          child: total > 0
              ? ExcludeSemantics(
                  child: LinearProgressIndicator(
                    value: (seconds / total).clamp(0.0, 1.0),
                    minHeight: 4 * scale,
                    color: ink,
                    backgroundColor: scheme.surfaceContainerHighest,
                  ),
                )
              : const SizedBox.shrink(),
        ),
        SizedBox(width: QuizmoSpace.md * scale),
        MemeClockTime(
          seconds: seconds,
          urgent: urgent,
          scale: scale,
          color: _tape,
        ),
      ],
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
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.end,
      spacing: 5 * scale,
      runSpacing: 8 * scale,
      children: [
        for (var index = 0; index < total; index++)
          AnimatedContainer(
            duration: QuizmoMotion.of(context, QuizmoMotion.fast),
            width: 9 * scale,
            height: 24 * scale,
            color: index < done ? _tape : scheme.surfaceContainerHighest,
          ),
      ],
    );
  }

  @override
  Duration get enterDuration => const Duration(milliseconds: 520);

  @override
  Widget enter(BuildContext context, double t, Widget child) {
    // The picture jumps sideways a few times before the tracking holds.
    const steps = 9;
    final step = (t * steps).floor();
    final left = 1 - t;
    final shift = t >= 1 ? 0.0 : (memeNoise(step, 3) - 0.5) * 90 * left;
    final lean = t >= 1 ? 0.0 : (memeNoise(step, 4) - 0.5) * 0.5 * left;
    return Opacity(
      opacity: t >= 1 ? 1 : 0.35 + 0.65 * memeNoise(step, 5),
      child: Transform(
        transform: Matrix4.identity()
          ..setEntry(0, 1, lean)
          ..setEntry(0, 3, shift),
        alignment: Alignment.center,
        child: child,
      ),
    );
  }

  @override
  Duration fxDuration(MemeFxKind kind) => kind == MemeFxKind.winner
      ? const Duration(milliseconds: 1600)
      : const Duration(milliseconds: 700);

  @override
  void paintFx(
    Canvas canvas,
    Size size, {
    required double t,
    required MemeFxKind kind,
    required ColorScheme scheme,
    required int seed,
  }) {
    final win = kind == MemeFxKind.winner;
    final fade = 1 - memePart(t, 0.6, 1);
    // The noise changes a dozen times and stands still in between.
    final step = (t * (win ? 22 : 9)).floor() + seed;
    final lines = win ? 9 : 4;
    for (var index = 0; index < lines; index++) {
      final y = memeNoise(step + index, 2) * size.height;
      final height =
          (2 + memeNoise(step + index, 3) * (win ? 26 : 10)) *
          (size.shortestSide / 400).clamp(0.6, 2.5);
      final shift = (memeNoise(step + index, 4) - 0.5) * size.width * 0.08;
      canvas
        ..drawRect(
          Rect.fromLTWH(shift - 4, y, size.width, height),
          Paint()..color = _fringeRed.withValues(alpha: 0.35 * fade),
        )
        ..drawRect(
          Rect.fromLTWH(shift + 4, y, size.width, height),
          Paint()..color = _fringeCyan.withValues(alpha: 0.35 * fade),
        )
        ..drawRect(
          Rect.fromLTWH(shift, y, size.width, height),
          Paint()
            ..color = Colors.white.withValues(
              alpha: (0.25 + memeNoise(step + index, 5) * 0.4) * fade,
            ),
        );
    }
    if (win) {
      // The picture rolls once: a bright bar runs from top to bottom.
      final roll = memePart(t, 0.05, 0.7, Curves.easeInOut);
      if (roll > 0 && roll < 1) {
        final bar = size.height * 0.16;
        canvas.drawRect(
          Rect.fromLTWH(0, -bar + (size.height + bar) * roll, size.width, bar),
          Paint()..color = Colors.white.withValues(alpha: 0.22),
        );
      }
    }
  }
}

/// Scan lines and the band where the tracking is off.
class _TrackingPainter extends CustomPainter {
  const _TrackingPainter(this.ink);
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = ink.withValues(alpha: 0.04)
      ..strokeWidth = 1;
    for (var y = 0.0; y < size.height; y += 3) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), line);
    }
    canvas.drawRect(
      Rect.fromLTWH(0, size.height * 0.86, size.width, size.height * 0.03),
      Paint()..color = ink.withValues(alpha: 0.05),
    );
  }

  @override
  bool shouldRepaint(_TrackingPainter oldDelegate) => ink != oldDelegate.ink;
}
