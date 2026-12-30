/// Applies the quiz design (#97) to the TV and the player views: colours,
/// font and the logo.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../memes/meme_look.dart';
import '../settings/look_style_settings.dart';
import 'app_look.dart';
import 'quizmo_theme.dart';
import 'question_media_view.dart';

/// System font families of each [QuizFont] (first match wins). Quizmo ships
/// no font files: a platform without these families shows the standard font.
const Map<QuizFont, List<String>> quizFontFamilies = {
  QuizFont.standard: [],
  QuizFont.serif: [
    'Georgia',
    'Noto Serif',
    'Times New Roman',
    'Times',
    'serif',
  ],
  QuizFont.monospace: [
    'Consolas',
    'Menlo',
    'Roboto Mono',
    'Courier New',
    'monospace',
  ],
};

/// The theme of [design] on top of the app theme for [brightness]; the
/// normal theme when the design is empty.
///
/// The brightness follows the background (light text on dark backgrounds),
/// so text keeps its contrast whatever colour the quiz uses.
ThemeData designedTheme(
  QuizDesign design,
  Brightness brightness, {
  ColorVision vision = ColorVision.off,
}) => _themes.of((
  design.isDefault,
  design.backgroundColor,
  design.accentColor,
  design.font,
  brightness,
  vision,
), () => _designedTheme(design, brightness, vision));

final _themes = ThemeMemory();

ThemeData _designedTheme(
  QuizDesign design,
  Brightness brightness,
  ColorVision vision,
) {
  final base = buildQuizmoTheme(brightness, vision: vision);
  if (design.isDefault) return base;
  final background = design.backgroundColor;
  final effective = background == null
      ? brightness
      : prefersLightText(background)
      ? Brightness.dark
      : Brightness.light;
  final accent = design.accentColor;
  // Without an accent the quiz keeps the Quizmo palette (a logo or a font
  // alone must not change any colour); with one, the palette grows from it.
  var scheme = accent == null
      ? buildQuizmoTheme(effective).colorScheme
      : ColorScheme.fromSeed(
          seedColor: Color(0xFF000000 | accent),
          brightness: effective,
        );
  if (accent != null) {
    scheme = scheme.copyWith(
      primary: Color(0xFF000000 | accent),
      onPrimary: prefersLightText(accent) ? Colors.white : Colors.black,
    );
  }
  if (background != null) {
    final surface = Color(0xFF000000 | background);
    scheme = scheme.copyWith(
      surface: surface,
      onSurface: prefersLightText(background) ? Colors.white : Colors.black,
    );
  }
  scheme = visionScheme(scheme, vision);
  var theme = buildQuizmoTheme(effective, vision: vision).copyWith(
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    canvasColor: scheme.surface,
    cardTheme: base.cardTheme.copyWith(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.6)),
      ),
    ),
    appBarTheme: base.appBarTheme.copyWith(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
    ),
  );
  // The lit fills (right answer, winner, buzzer) follow the quiz's accent
  // instead of the marquee gold.
  if (accent != null) {
    final colors = theme.extension<QuizmoColors>();
    if (colors != null) {
      theme = theme.copyWith(
        extensions: [
          ...theme.extensions.values.where((e) => e is! QuizmoColors),
          colors.copyWith(
            marquee: Color(0xFF000000 | accent),
            onMarquee: prefersLightText(accent) ? Colors.white : Colors.black,
          ),
        ],
      );
    }
  }
  final families = quizFontFamilies[design.font]!;
  if (families.isNotEmpty) {
    TextTheme withFont(TextTheme text) => text.apply(
      fontFamily: families.first,
      fontFamilyFallback: families.skip(1).toList(),
    );
    theme = theme.copyWith(
      textTheme: withFont(theme.textTheme),
      primaryTextTheme: withFont(theme.primaryTextTheme),
    );
  }
  return theme;
}

/// Gives [child] the theme of [design] (unchanged when the design is empty)
/// in the style of the session (#149) and the matching default text style.
///
/// The circus is the app's own theme; every other style (and every style of
/// a Meme-Party, the circus included) is a [MemeLook] below the colours and
/// the font of [design]. With [followDevice] (player devices) the device's
/// own choice in the settings ([LookStyleSettings]) wins over [style].
class QuizDesignTheme extends StatelessWidget {
  /// Applies [design] to [child].
  const QuizDesignTheme({
    required this.design,
    required this.child,
    this.style,
    this.party = false,
    this.followDevice = false,
    super.key,
  });

  /// The theme of [game]'s design and session style.
  factory QuizDesignTheme.of(
    GameState? game, {
    required Widget child,
    bool followDevice = false,
    Key? key,
  }) => QuizDesignTheme(
    key: key,
    design: game?.design ?? QuizDesign.none,
    style: game?.sessionStyle,
    party: game?.meme != null,
    followDevice: followDevice,
    child: child,
  );

  /// The design of the quiz on stage.
  final QuizDesign design;

  /// The style of the session; `null` (no game yet) is the circus.
  final LookStyle? style;

  /// Whether a Meme-Party is on stage: its views need a skin, so even the
  /// circus comes as a [MemeLook] there.
  final bool party;

  /// Whether the device's own style choice applies (players, not the TV).
  final bool followDevice;

  /// The themed views.
  final Widget child;

  /// Whether [context] stands in a theme of its own (a design or a style
  /// other than the plain circus), so a page paints its own surface.
  static bool themedOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Themed>()?.themed ?? false;

  @override
  Widget build(BuildContext context) {
    // The TV never takes over the style of the app it runs in.
    if (!followDevice) return _build(context, style ?? LookStyle.circus);
    final settings = LookStyleSettings.instance;
    // Reads the stored choice once per app start (later calls do nothing).
    settings.load();
    return ValueListenableBuilder<LookStyle?>(
      valueListenable: settings.choice,
      builder: (context, choice, _) => _build(context, choice ?? style),
    );
  }

  Widget _build(BuildContext context, LookStyle? style) {
    if (style != null && (party || style != LookStyle.circus)) {
      return MemeLook(
        style: style,
        design: design,
        child: _Themed(themed: true, child: child),
      );
    }
    // The circus is the app's own theme unless the app wears another style
    // (#162); without a game the app's style stays.
    final inApp = style == null || AppLook.styleOf(context) == LookStyle.circus;
    if (design.isDefault && inApp) {
      return _Themed(themed: false, child: child);
    }
    final theme = designedTheme(
      design,
      AppLook.brightnessOf(context),
      vision: AppLook.visionOf(context),
    );
    final families = quizFontFamilies[design.font]!;
    return Theme(
      data: theme,
      child: DefaultTextStyle.merge(
        style: TextStyle(
          color: theme.colorScheme.onSurface,
          fontFamily: families.firstOrNull ?? QuizmoFonts.body,
          fontFamilyFallback: families.skip(1).toList(),
        ),
        child: _Themed(themed: true, child: child),
      ),
    );
  }
}

class _Themed extends InheritedWidget {
  const _Themed({required this.themed, required super.child});

  final bool themed;

  @override
  bool updateShouldNotify(_Themed old) => old.themed != themed;
}

/// The logo of [design] at [height], or nothing when the quiz has none.
/// Loads like every other medium (embedded bytes, preload, media route) and
/// stays invisible while loading or on failure.
class DesignLogo extends StatelessWidget {
  /// Shows the logo of [design].
  const DesignLogo({
    required this.design,
    required this.height,
    this.baseUri,
    super.key,
  });

  /// The design whose logo is shown.
  final QuizDesign design;

  /// Height of the logo; the width follows its aspect ratio.
  final double height;

  /// Media address of the session, when not inherited.
  final Uri? baseUri;

  @override
  Widget build(BuildContext context) {
    final logo = design.logo;
    if (logo == null) return const SizedBox.shrink();
    final ratio = logo.aspectRatio ?? 1;
    return Semantics(
      label: 'Logo',
      image: true,
      child: SizedBox(
        key: const ValueKey('design-logo'),
        height: height,
        width: height * ratio,
        child: LoadedImage(
          image: ImageAttachment(asset: logo, zoom: false),
          baseUri: baseUri,
          quiet: true,
          builder: (context, picture, _) => picture,
        ),
      ),
    );
  }
}
