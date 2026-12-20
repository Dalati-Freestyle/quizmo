/// The quiet style: a gallery wall. Neutral greys, one violet accent,
/// hairlines and hardly any motion; the memes are the only loud thing.
library;

import 'package:material_ui/material_ui.dart';

import '../../../core/models/models.dart';
import '../../common/quizmo_theme.dart';
import '../meme_skin.dart';

/// The gallery style.
final class GallerySkin extends MemeSkin {
  const GallerySkin();

  @override
  LookStyle get style => LookStyle.gallery;
  @override
  String get label => 'Galerie';
  @override
  IconData get icon => Icons.crop_square;

  @override
  ColorScheme scheme(Brightness brightness) => brightness == Brightness.dark
      ? memeScheme(
          brightness: brightness,
          surface: const Color(0xFF0F1012),
          ladder: const [
            Color(0xFF0A0B0C),
            Color(0xFF16181B),
            Color(0xFF1B1D21),
            Color(0xFF22252A),
            Color(0xFF2B2F35),
          ],
          ink: const Color(0xFFF2F3F5),
          quiet: const Color(0xFFA9AEB8),
          line: const Color(0xFF7A808B),
          faintLine: const Color(0xFF2E3238),
          primary: const Color(0xFF9B8CFF),
          onPrimary: const Color(0xFF120B3A),
          primaryContainer: const Color(0xFF2A2552),
          onPrimaryContainer: const Color(0xFFDCD7FF),
        )
      : memeScheme(
          brightness: brightness,
          surface: const Color(0xFFF6F6F7),
          ladder: const [
            Color(0xFFFFFFFF),
            Color(0xFFFFFFFF),
            Color(0xFFF0F1F3),
            Color(0xFFEAEBEE),
            Color(0xFFE2E4E8),
          ],
          ink: const Color(0xFF131417),
          quiet: const Color(0xFF555B66),
          line: const Color(0xFF7D838E),
          faintLine: const Color(0xFFDCDFE4),
          primary: const Color(0xFF5746E0),
          onPrimary: const Color(0xFFFFFFFF),
          primaryContainer: const Color(0xFFE6E2FF),
          onPrimaryContainer: const Color(0xFF1D1466),
        );

  @override
  Widget frame(
    BuildContext context,
    Widget child, {
    int seed = 0,
    bool highlight = false,
    double scale = 1,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final corners = BorderRadius.circular(QuizmoRadius.lg);
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: corners,
        border: Border.all(
          color: highlight ? scheme.primary : scheme.outlineVariant,
          width: highlight ? 2 * scale : 1,
        ),
      ),
      child: ClipRRect(borderRadius: corners, child: child),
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
    return Row(
      children: [
        Expanded(
          child: total > 0
              ? ExcludeSemantics(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(QuizmoRadius.pill),
                    child: LinearProgressIndicator(
                      value: (seconds / total).clamp(0.0, 1.0),
                      minHeight: 4 * scale,
                      color: urgent ? scheme.error : scheme.primary,
                      backgroundColor: scheme.surfaceContainerHighest,
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
        SizedBox(width: QuizmoSpace.md * scale),
        MemeClockTime(seconds: seconds, urgent: urgent, scale: scale),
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
      spacing: 6 * scale,
      runSpacing: 6 * scale,
      children: [
        for (var index = 0; index < total; index++)
          AnimatedContainer(
            duration: QuizmoMotion.of(context, QuizmoMotion.base),
            width: 28 * scale,
            height: 6 * scale,
            decoration: BoxDecoration(
              color: index < done
                  ? scheme.primary
                  : scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(QuizmoRadius.pill),
            ),
          ),
      ],
    );
  }

  @override
  Duration get enterDuration => QuizmoMotion.base;

  @override
  Widget enter(BuildContext context, double t, Widget child) =>
      Opacity(opacity: Curves.easeOut.transform(t), child: child);

  @override
  Duration fxDuration(MemeFxKind kind) => Duration.zero;

  @override
  void paintFx(
    Canvas canvas,
    Size size, {
    required double t,
    required MemeFxKind kind,
    required ColorScheme scheme,
    required int seed,
  }) {}
}
