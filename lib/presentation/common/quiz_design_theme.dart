/// Applies the quiz design (#97) to the TV and the player views: colours,
/// font and the logo.
library;

import 'package:flutter/material.dart';

import '../../core/models/models.dart';
import '../app.dart';
import '../memes/meme_look.dart';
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
ThemeData designedTheme(QuizDesign design, Brightness brightness) {
  final base = QuizmoApp.buildTheme(brightness);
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
      ? QuizmoApp.buildTheme(effective).colorScheme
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
  var theme = QuizmoApp.buildTheme(effective).copyWith(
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
/// and the matching default text style.
class QuizDesignTheme extends StatelessWidget {
  /// Applies [design] to [child].
  const QuizDesignTheme({
    required this.design,
    required this.child,
    this.memeStyle,
    super.key,
  });

  /// The design of the quiz on stage.
  final QuizDesign design;

  /// The style of the Meme-Party on stage, `null` for every other quiz: a
  /// party has its own look ([MemeLook]) below the colours and the font of
  /// [design].
  final MemeStyle? memeStyle;

  /// The themed views.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (memeStyle case final style?) {
      return MemeLook(style: style, design: design, child: child);
    }
    if (design.isDefault) return child;
    final theme = designedTheme(design, Theme.of(context).brightness);
    final families = quizFontFamilies[design.font]!;
    return Theme(
      data: theme,
      child: DefaultTextStyle.merge(
        style: TextStyle(
          color: theme.colorScheme.onSurface,
          fontFamily: families.firstOrNull,
          fontFamilyFallback: families.skip(1).toList(),
        ),
        child: child,
      ),
    );
  }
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
