/// Design tokens and the Material 3 theme of Quizmo.
///
/// One source of truth for colour, type, spacing, radii and motion. Views
/// read colours from `Theme.of(context).colorScheme` and [QuizmoColors], and
/// distances from [QuizmoSpace] / [QuizmoRadius]; they never introduce their
/// own hex values or font families.
///
/// Direction: "circus at night". A warm, almost black ring, marquee gold as
/// the one dominant colour (black lettering on it) and big-top red as the
/// rare accent (`tertiary`) for what the room must not miss: the leader, an
/// urgent clock, the player at the buzzer. Poster lettering for the few big
/// titles, a sunburst behind entry screens and bulbs ([MarqueeLights]) where
/// the show announces itself.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';

import '../../core/models/color_vision.dart';

/// Font families bundled with the app (`assets/fonts/ui/`, SIL OFL 1.1).
abstract final class QuizmoFonts {
  /// Poster lettering for the few biggest titles (`textTheme.display*`).
  static const String poster = 'Bowlby One';

  /// Headlines and numbers that carry the show.
  static const String display = 'Bricolage Grotesque';

  /// Everything that is read rather than seen.
  static const String body = 'Figtree';
}

/// Spacing scale. One unit (4) and nothing in between.
abstract final class QuizmoSpace {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;
  static const double xxxl = 48;
}

/// Corner radii.
abstract final class QuizmoRadius {
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;

  /// Fully rounded ends (pills, badges).
  static const double pill = 999;
}

/// Durations and curves. Motion only where it tells something: a state
/// changed, a result came in, something needs attention.
abstract final class QuizmoMotion {
  /// Hover, press, small state flips.
  static const Duration fast = Duration(milliseconds: 120);

  /// Appearing and disappearing content.
  static const Duration base = Duration(milliseconds: 220);

  /// Reveals and stage changes.
  static const Duration slow = Duration(milliseconds: 420);

  /// Things that arrive.
  static const Curve enter = Curves.easeOutCubic;

  /// Things that leave.
  static const Curve exit = Curves.easeInCubic;

  /// Things that move from one place to another.
  static const Curve move = Curves.easeInOutCubic;

  /// Whether the device asks for reduced motion.
  static bool reduced(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  /// [duration], or no time at all when the device asks for reduced motion.
  static Duration of(BuildContext context, Duration duration) =>
      reduced(context) ? Duration.zero : duration;
}

/// Semantic colours the Material scheme has no role for.
///
/// Always pair them with an icon or text: colour is never the only signal.
@immutable
class QuizmoColors extends ThemeExtension<QuizmoColors> {
  /// Creates the semantic colours.
  const QuizmoColors({
    required this.success,
    required this.onSuccess,
    required this.successContainer,
    required this.onSuccessContainer,
    required this.warning,
    required this.onWarning,
    required this.warningContainer,
    required this.onWarningContainer,
    required this.stageGlow,
    this.marquee = kQuizmoSeed,
    this.onMarquee = const Color(0xFF1A1400),
    this.decorated = true,
    this.vision = ColorVision.off,
  });

  /// Right, done, connected. Text and icons on a surface.
  final Color success;

  /// Content on a [success] fill.
  final Color onSuccess;

  /// Quiet fill for "right" areas.
  final Color successContainer;

  /// Content on [successContainer].
  final Color onSuccessContainer;

  /// Attention, time running out. Text and icons on a surface.
  final Color warning;

  /// Content on a [warning] fill.
  final Color onWarning;

  /// Quiet fill for "attention" areas.
  final Color warningContainer;

  /// Content on [warningContainer].
  final Color onWarningContainer;

  /// Tint of the light behind the stage ([QuizmoBackdrop]). Decoration only,
  /// never behind text without a surface in between.
  final Color stageGlow;

  /// The gold of the marquee as a fill, the same in both themes: for the
  /// few lit things (the right answer at the reveal, the winner's block, the
  /// buzzer). In the light theme `primary` is ink, so use this where the
  /// thing must be gold whatever the theme. Never as text on a surface.
  final Color marquee;

  /// Content on a [marquee] fill.
  final Color onMarquee;

  /// Whether the show decoration is painted: the sunburst backdrop, bulbs,
  /// the awning, the spotlight and the fuse sparks. A look without them
  /// (the Meme-Party) sets it to false and every painted block stays plain.
  final bool decorated;

  /// The colour vision mode of this screen (#163), for team and series
  /// colours ([paintedTeamColor]).
  final ColorVision vision;

  /// The semantic colours of [context].
  static QuizmoColors of(BuildContext context) =>
      Theme.of(context).extension<QuizmoColors>() ?? dark;

  /// Colours of the dark theme.
  static const QuizmoColors dark = QuizmoColors(
    success: Color(0xFF6DD99A),
    onSuccess: Color(0xFF00391C),
    successContainer: Color(0xFF12492B),
    onSuccessContainer: Color(0xFFA6F2C0),
    warning: Color(0xFFFFB02E),
    onWarning: Color(0xFF2E1C00),
    warningContainer: Color(0xFF553600),
    onWarningContainer: Color(0xFFFFDDA8),
    stageGlow: Color(0xFFFFB300),
  );

  /// Colours of the light theme.
  static const QuizmoColors light = QuizmoColors(
    success: Color(0xFF1B7A43),
    onSuccess: Color(0xFFFFFFFF),
    successContainer: Color(0xFFC9F2D6),
    onSuccessContainer: Color(0xFF00391C),
    warning: Color(0xFF8A5A00),
    onWarning: Color(0xFFFFFFFF),
    warningContainer: Color(0xFFFFDEA3),
    onWarningContainer: Color(0xFF2B1B00),
    stageGlow: Color(0xFFFFC400),
  );

  @override
  QuizmoColors copyWith({
    Color? success,
    Color? onSuccess,
    Color? successContainer,
    Color? onSuccessContainer,
    Color? warning,
    Color? onWarning,
    Color? warningContainer,
    Color? onWarningContainer,
    Color? stageGlow,
    Color? marquee,
    Color? onMarquee,
    bool? decorated,
    ColorVision? vision,
  }) => QuizmoColors(
    success: success ?? this.success,
    onSuccess: onSuccess ?? this.onSuccess,
    successContainer: successContainer ?? this.successContainer,
    onSuccessContainer: onSuccessContainer ?? this.onSuccessContainer,
    warning: warning ?? this.warning,
    onWarning: onWarning ?? this.onWarning,
    warningContainer: warningContainer ?? this.warningContainer,
    onWarningContainer: onWarningContainer ?? this.onWarningContainer,
    stageGlow: stageGlow ?? this.stageGlow,
    marquee: marquee ?? this.marquee,
    onMarquee: onMarquee ?? this.onMarquee,
    decorated: decorated ?? this.decorated,
    vision: vision ?? this.vision,
  );

  @override
  QuizmoColors lerp(QuizmoColors? other, double t) {
    if (other == null) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return QuizmoColors(
      success: mix(success, other.success),
      onSuccess: mix(onSuccess, other.onSuccess),
      successContainer: mix(successContainer, other.successContainer),
      onSuccessContainer: mix(onSuccessContainer, other.onSuccessContainer),
      warning: mix(warning, other.warning),
      onWarning: mix(onWarning, other.onWarning),
      warningContainer: mix(warningContainer, other.warningContainer),
      onWarningContainer: mix(onWarningContainer, other.onWarningContainer),
      stageGlow: mix(stageGlow, other.stageGlow),
      marquee: mix(marquee, other.marquee),
      onMarquee: mix(onMarquee, other.onMarquee),
      decorated: t < 0.5 ? decorated : other.decorated,
      vision: t < 0.5 ? vision : other.vision,
    );
  }
}

/// The colour to paint for the stored team colour [argb] on this screen. Every
/// mark of a team or a chart series goes through here, never `Color(argb)`.
Color paintedTeamColor(BuildContext context, int argb) =>
    Color(QuizmoColors.of(context).vision.paintValue(argb));

/// The error colours of [scheme] in the colour vision mode [vision].
ColorScheme visionScheme(ColorScheme scheme, ColorVision vision) =>
    switch (vision.status(dark: scheme.brightness == Brightness.dark)) {
      null => scheme,
      final status => scheme.copyWith(
        error: Color(status.error),
        onError: Color(status.onError),
        errorContainer: Color(status.errorContainer),
        onErrorContainer: Color(status.onErrorContainer),
      ),
    };

QuizmoColors _visionColors(
  QuizmoColors colors,
  ColorVision vision,
  Brightness brightness,
) => switch (vision.status(dark: brightness == Brightness.dark)) {
  null => colors,
  final status => colors.copyWith(
    vision: vision,
    success: Color(status.success),
    onSuccess: Color(status.onSuccess),
    successContainer: Color(status.successContainer),
    onSuccessContainer: Color(status.onSuccessContainer),
    warning: Color(status.warning),
    onWarning: Color(status.onWarning),
    warningContainer: Color(status.warningContainer),
    onWarningContainer: Color(status.onWarningContainer),
  ),
};

/// The brand colour: signal yellow, the light of a game-show marquee.
const Color kQuizmoSeed = Color(0xFFFFD23F);

/// The circus palette for [brightness] (the Meme-Party's circus style uses
/// it too, #149).
ColorScheme quizmoScheme(Brightness brightness) => _scheme(brightness);

ColorScheme _scheme(Brightness brightness) {
  final seeded = ColorScheme.fromSeed(
    seedColor: kQuizmoSeed,
    brightness: brightness,
  );
  // Only the error roles of the generator stay. Everything else is set by
  // hand: a warm, almost black stage, yellow as the one dominant colour
  // (black text on it), warm neutrals for quiet controls and coral as the
  // rare accent (`tertiary`).
  return brightness == Brightness.dark
      ? seeded.copyWith(
          surface: const Color(0xFF140F0D),
          surfaceDim: const Color(0xFF0C0B09),
          surfaceBright: const Color(0xFF3A352D),
          surfaceContainerLowest: const Color(0xFF0A0907),
          surfaceContainerLow: const Color(0xFF1B1814),
          surfaceContainer: const Color(0xFF221E19),
          surfaceContainerHigh: const Color(0xFF2C2721),
          surfaceContainerHighest: const Color(0xFF373129),
          onSurface: const Color(0xFFF4EFE6),
          onSurfaceVariant: const Color(0xFFC9C0B2),
          outline: const Color(0xFF968C7C),
          outlineVariant: const Color(0xFF4A4338),
          primary: const Color(0xFFFFD23F),
          onPrimary: const Color(0xFF1A1400),
          primaryContainer: const Color(0xFF4A3A00),
          onPrimaryContainer: const Color(0xFFFFE594),
          secondary: const Color(0xFFD8CDBA),
          onSecondary: const Color(0xFF2A241A),
          secondaryContainer: const Color(0xFF3A342A),
          onSecondaryContainer: const Color(0xFFF0E6D4),
          tertiary: const Color(0xFFFF5340),
          onTertiary: const Color(0xFF2B0500),
          tertiaryContainer: const Color(0xFF6E1710),
          onTertiaryContainer: const Color(0xFFFFD6D0),
          // Errors lean to rose so that they never read as the red accent.
          error: const Color(0xFFFF8FA8),
          onError: const Color(0xFF3D0014),
          errorContainer: const Color(0xFF5E1230),
          onErrorContainer: const Color(0xFFFFD9E2),
          inverseSurface: const Color(0xFFF4EFE6),
          onInverseSurface: const Color(0xFF1B1814),
          inversePrimary: const Color(0xFF6B5200),
          surfaceTint: Colors.transparent,
        )
      : seeded.copyWith(
          surface: const Color(0xFFFAF6EE),
          surfaceDim: const Color(0xFFDDD5C6),
          surfaceBright: const Color(0xFFFFFFFF),
          surfaceContainerLowest: const Color(0xFFFFFFFF),
          surfaceContainerLow: const Color(0xFFF4EFE5),
          surfaceContainer: const Color(0xFFEEE8DC),
          surfaceContainerHigh: const Color(0xFFE8E1D3),
          surfaceContainerHighest: const Color(0xFFE1D9CA),
          onSurface: const Color(0xFF1B1814),
          onSurfaceVariant: const Color(0xFF4F483C),
          outline: const Color(0xFF7A7061),
          outlineVariant: const Color(0xFFD5CCBB),
          // On paper the marquee turns around: ink buttons, yellow type.
          primary: const Color(0xFF1F1B14),
          onPrimary: const Color(0xFFFFD23F),
          primaryContainer: const Color(0xFFFFE07A),
          onPrimaryContainer: const Color(0xFF2A2000),
          secondary: const Color(0xFF5C5446),
          onSecondary: const Color(0xFFFFFFFF),
          secondaryContainer: const Color(0xFFEDE5D6),
          onSecondaryContainer: const Color(0xFF2A241A),
          tertiary: const Color(0xFFB3261E),
          onTertiary: const Color(0xFFFFFFFF),
          tertiaryContainer: const Color(0xFFFFD9D2),
          onTertiaryContainer: const Color(0xFF3B0906),
          inverseSurface: const Color(0xFF2C2721),
          onInverseSurface: const Color(0xFFF4EFE6),
          inversePrimary: const Color(0xFFFFD23F),
          surfaceTint: Colors.transparent,
        );
}

TextTheme _textTheme(
  TextTheme base,
  ColorScheme scheme, {
  required bool plain,
}) {
  // The plain look sets everything in the body face: weight and size carry
  // the hierarchy, no poster lettering.
  TextStyle? display(TextStyle? style, {double tracking = -0.5}) =>
      style?.copyWith(
        fontFamily: plain ? QuizmoFonts.body : QuizmoFonts.display,
        fontWeight: plain ? FontWeight.w700 : FontWeight.w800,
        letterSpacing: tracking,
        height: plain ? 1.15 : 1.08,
      );
  TextStyle? poster(TextStyle? style) => plain
      ? display(style, tracking: -1)
      : style?.copyWith(
          fontFamily: QuizmoFonts.poster,
          fontWeight: FontWeight.w400,
          letterSpacing: 0,
          height: 1.05,
        );
  final body = base.apply(
    fontFamily: QuizmoFonts.body,
    bodyColor: scheme.onSurface,
    displayColor: scheme.onSurface,
  );
  return body.copyWith(
    displayLarge: poster(body.displayLarge),
    displayMedium: poster(body.displayMedium),
    displaySmall: poster(body.displaySmall),
    headlineLarge: display(body.headlineLarge, tracking: -0.8),
    headlineMedium: display(body.headlineMedium, tracking: -0.6),
    headlineSmall: display(body.headlineSmall),
    titleLarge: display(body.titleLarge, tracking: -0.3),
    titleMedium: body.titleMedium?.copyWith(fontWeight: FontWeight.w600),
    titleSmall: body.titleSmall?.copyWith(fontWeight: FontWeight.w600),
    labelLarge: body.labelLarge?.copyWith(
      fontWeight: FontWeight.w600,
      letterSpacing: 0.1,
    ),
  );
}

/// Themes by what they are made of. The game asks for its theme with every
/// snapshot, and two themes made of the same parts do not count as equal:
/// every widget below would build again (#216). The editor of a design runs
/// through many colours, so only the last few stay.
final class ThemeMemory {
  final _themes = <Object, ThemeData>{};

  /// The theme of [parts], made with [build] when it is new.
  ThemeData of(Object parts, ThemeData Function() build) {
    // The platform decides about density and scrolling (tests switch it).
    final key = (parts, defaultTargetPlatform);
    final theme = _themes.remove(key) ?? build();
    if (_themes.length >= 12) _themes.remove(_themes.keys.first);
    return _themes[key] = theme;
  }
}

/// Builds the Quizmo theme for [brightness].
///
/// [scheme] and [colors] replace the circus palette and [plain] drops the
/// poster and display faces and softens the edges: together they make
/// another look out of the same component themes (see `meme_look.dart`).
ThemeData buildQuizmoTheme(
  Brightness brightness, {
  ColorScheme? scheme,
  QuizmoColors? colors,
  bool plain = false,
  ColorVision vision = ColorVision.off,
}) {
  scheme = visionScheme(scheme ?? _scheme(brightness), vision);
  final base = ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    visualDensity: VisualDensity.adaptivePlatformDensity,
  );
  final text = _textTheme(base.textTheme, scheme, plain: plain);
  final control = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(
      plain ? QuizmoRadius.md : QuizmoRadius.sm,
    ),
  );
  final edge = plain ? 1.0 : 1.5;
  // The main action speaks in the display face: black on yellow, like the
  // lettering of a marquee.
  final marquee = WidgetStatePropertyAll<TextStyle>(
    TextStyle(
      fontFamily: plain ? QuizmoFonts.body : QuizmoFonts.display,
      fontWeight: plain ? FontWeight.w700 : FontWeight.w800,
      fontSize: 15,
      letterSpacing: 0,
    ),
  );
  const labelWeight = WidgetStatePropertyAll<TextStyle>(
    TextStyle(
      fontFamily: QuizmoFonts.body,
      fontWeight: FontWeight.w700,
      fontSize: 14,
      letterSpacing: 0.1,
    ),
  );
  OutlineInputBorder field(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(QuizmoRadius.sm),
        borderSide: BorderSide(color: color, width: width),
      );

  return base.copyWith(
    textTheme: text,
    primaryTextTheme: _textTheme(base.primaryTextTheme, scheme, plain: plain),
    scaffoldBackgroundColor: scheme.surface,
    extensions: [
      _visionColors(
        colors ??
            (brightness == Brightness.dark
                ? QuizmoColors.dark
                : QuizmoColors.light),
        vision,
        brightness,
      ),
    ],
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      elevation: 0,
      titleTextStyle: text.titleLarge?.copyWith(fontSize: 20),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(
          plain ? QuizmoRadius.lg : QuizmoRadius.md,
        ),
        side: BorderSide(color: scheme.outlineVariant, width: edge),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      filled: true,
      fillColor: scheme.surfaceContainerLowest,
      border: field(scheme.outline),
      enabledBorder: field(scheme.outline),
      focusedBorder: field(scheme.primary, 2),
      errorBorder: field(scheme.error),
      focusedErrorBorder: field(scheme.error, 2),
      disabledBorder: field(scheme.outlineVariant),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(44),
        shape: control,
      ).copyWith(textStyle: marquee),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: control,
        foregroundColor: scheme.onSurface,
        side: BorderSide(
          color: plain ? scheme.outlineVariant : scheme.outline,
          width: edge,
        ),
      ).copyWith(textStyle: labelWeight),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(shape: control)
          .copyWith(textStyle: labelWeight),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        shape: control,
        elevation: 0,
      ).copyWith(textStyle: labelWeight),
    ),
    chipTheme: ChipThemeData(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(QuizmoRadius.sm),
      ),
      side: BorderSide(color: scheme.outlineVariant),
    ),
    dialogTheme: DialogThemeData(
      // Darker than the 32 % of material_ui: a dialog has to stand out from a
      // dark page too.
      barrierColor: Colors.black54,
      backgroundColor: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(QuizmoRadius.lg),
        side: BorderSide(color: scheme.outlineVariant, width: edge),
      ),
      titleTextStyle: text.headlineSmall,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      modalBarrierColor: Colors.black54,
      backgroundColor: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(QuizmoRadius.md),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: scheme.inverseSurface,
      contentTextStyle: text.bodyMedium?.copyWith(
        color: scheme.onInverseSurface,
      ),
      actionTextColor: scheme.inversePrimary,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: scheme.inverseSurface,
        borderRadius: BorderRadius.circular(QuizmoRadius.sm),
      ),
      textStyle: text.bodySmall?.copyWith(color: scheme.onInverseSurface),
      waitDuration: const Duration(milliseconds: 400),
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant.withValues(alpha: 0.7),
      thickness: 1,
      space: 1,
    ),
    listTileTheme: ListTileThemeData(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(QuizmoRadius.md),
      ),
      iconColor: scheme.onSurfaceVariant,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: scheme.primary,
      linearTrackColor: scheme.surfaceContainerHighest,
      circularTrackColor: scheme.surfaceContainerHighest,
    ),
  );
}

/// The ring before the show: the surface colour, a sunburst of big-top rays
/// from above and two soft glows.
///
/// Static and cheap (one painter, no animation, no blur). Put it behind
/// entry, lobby and waiting screens and the TV; content needing a calm ground
/// sits on cards.
class QuizmoBackdrop extends StatelessWidget {
  /// Creates the backdrop behind [child].
  const QuizmoBackdrop({required this.child, this.intensity = 1, super.key});

  /// What stands in the light.
  final Widget child;

  /// Strength of rays and glows, 0 (plain surface) to 1.
  final double intensity;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = QuizmoColors.of(context);
    if (!colors.decorated) {
      return ColoredBox(color: scheme.surface, child: child);
    }
    return RepaintBoundary(
      child: CustomPaint(
        painter: _BigTopPainter(
          surface: scheme.surface,
          ray: colors.stageGlow,
          ember: scheme.tertiary,
          dark: scheme.brightness == Brightness.dark,
          strength: intensity.clamp(0.0, 1.0),
        ),
        child: child,
      ),
    );
  }
}

class _BigTopPainter extends CustomPainter {
  const _BigTopPainter({
    required this.surface,
    required this.ray,
    required this.ember,
    required this.dark,
    required this.strength,
  });

  final Color surface;
  final Color ray;
  final Color ember;
  final bool dark;
  final double strength;

  static const int _rays = 18;

  @override
  void paint(Canvas canvas, Size size) {
    final area = Offset.zero & size;
    canvas.drawRect(area, Paint()..color = surface);
    if (strength == 0 || size.isEmpty) return;

    // The tent pole stands above the upper edge, so the rays fan downwards.
    final pole = Offset(size.width / 2, -size.height * 0.18);
    final reach = math.sqrt(
      size.width * size.width / 4 + size.height * size.height * 1.4,
    );
    final rays = Paint()
      ..shader = RadialGradient(
        colors: [
          ray.withValues(alpha: (dark ? 0.13 : 0.20) * strength),
          ray.withValues(alpha: (dark ? 0.035 : 0.06) * strength),
          ray.withValues(alpha: 0),
        ],
        stops: const [0, 0.55, 1],
      ).createShader(Rect.fromCircle(center: pole, radius: reach));
    const sweep = math.pi / _rays;
    final wedges = Path();
    for (var index = 0; index < _rays; index += 2) {
      final start = index * sweep;
      wedges
        ..moveTo(pole.dx, pole.dy)
        ..lineTo(
          pole.dx + reach * math.cos(start),
          pole.dy + reach * math.sin(start),
        )
        ..lineTo(
          pole.dx + reach * math.cos(start + sweep),
          pole.dy + reach * math.sin(start + sweep),
        )
        ..close();
    }
    canvas
      ..save()
      ..clipRect(area)
      ..drawPath(wedges, rays)
      ..restore();

    // Footlights: a red ember from the lower corner.
    canvas.drawRect(
      area,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(1.1, 1.25),
          radius: 1.1,
          colors: [
            ember.withValues(alpha: (dark ? 0.16 : 0.10) * strength),
            ember.withValues(alpha: 0),
          ],
        ).createShader(area),
    );
  }

  @override
  bool shouldRepaint(_BigTopPainter oldDelegate) =>
      surface != oldDelegate.surface ||
      ray != oldDelegate.ray ||
      ember != oldDelegate.ember ||
      dark != oldDelegate.dark ||
      strength != oldDelegate.strength;
}

/// A row of marquee bulbs: decoration for the places where the show
/// announces itself (home, lobby, final page). Not a progress indicator and
/// invisible to screen readers.
class MarqueeLights extends StatelessWidget {
  /// Creates a row of bulbs as wide as its parent.
  const MarqueeLights({this.bulb = 8, this.gap = 14, this.color, super.key});

  /// Diameter of a bulb.
  final double bulb;

  /// Space between two bulbs.
  final double gap;

  /// Colour of the lit bulbs, the brand gold by default.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = QuizmoColors.of(context);
    // Keeps its height, so nothing around it moves.
    if (!colors.decorated) return SizedBox(height: bulb * 2);
    final lit = color ?? colors.stageGlow;
    return ExcludeSemantics(
      child: SizedBox(
        height: bulb * 2,
        width: double.infinity,
        child: CustomPaint(
          painter: _BulbPainter(
            lit: lit,
            dim: scheme.outlineVariant,
            bulb: bulb,
            gap: gap,
          ),
        ),
      ),
    );
  }
}

class _BulbPainter extends CustomPainter {
  const _BulbPainter({
    required this.lit,
    required this.dim,
    required this.bulb,
    required this.gap,
  });

  final Color lit;
  final Color dim;
  final double bulb;
  final double gap;

  @override
  void paint(Canvas canvas, Size size) {
    final step = bulb + gap;
    final count = ((size.width + gap) / step).floor();
    if (count <= 0) return;
    final centre = Offset(bulb / 2, size.height / 2);
    final halo = Paint()..color = lit.withValues(alpha: 0.22);
    final on = Paint()..color = lit;
    final off = Paint()..color = dim;
    for (var index = 0; index < count; index++) {
      final at = centre.translate(index * step, 0);
      // Every other bulb is lit, like a chaser caught in a photograph.
      if (index.isEven) {
        canvas
          ..drawCircle(at, bulb, halo)
          ..drawCircle(at, bulb / 2, on);
      } else {
        canvas.drawCircle(at, bulb / 2, off);
      }
    }
  }

  @override
  bool shouldRepaint(_BulbPainter oldDelegate) =>
      lit != oldDelegate.lit ||
      dim != oldDelegate.dim ||
      bulb != oldDelegate.bulb ||
      gap != oldDelegate.gap;
}
