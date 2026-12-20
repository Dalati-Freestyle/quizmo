/// The look of the app outside of a game (#162): its style for every page
/// and dialog. Stands above the `MaterialApp`, so pushed pages find it too.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../memes/meme_look.dart';
import 'quizmo_theme.dart';

/// Says which style the app wears and how bright it is.
///
/// Themes below read the brightness here and not from the theme around them:
/// a style that only exists in one brightness (newspaper, arcade) would
/// otherwise decide for every style inside it.
class AppLook extends InheritedWidget {
  /// Announces [style] and [brightness] to [child].
  const AppLook({
    required this.style,
    required this.brightness,
    this.vision = ColorVision.off,
    required super.child,
    super.key,
  });

  final LookStyle style;
  final Brightness brightness;

  /// The colour vision mode of the screen (#163).
  final ColorVision vision;

  static AppLook? _of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppLook>();

  /// The style of the app around [context]; the circus without one.
  static LookStyle styleOf(BuildContext context) =>
      _of(context)?.style ?? LookStyle.circus;

  /// The brightness the device asks for.
  static Brightness brightnessOf(BuildContext context) =>
      _of(context)?.brightness ?? Theme.of(context).brightness;

  /// The colour vision mode of the screen.
  static ColorVision visionOf(BuildContext context) =>
      _of(context)?.vision ?? QuizmoColors.of(context).vision;

  @override
  bool updateShouldNotify(AppLook old) =>
      old.style != style ||
      old.brightness != brightness ||
      old.vision != vision;
}

/// The theme of the app in [style]: the circus as it is, every other style
/// as palette and type without its painted blocks (those stay in the game).
ThemeData appLookTheme(
  LookStyle style,
  Brightness brightness, {
  ColorVision vision = ColorVision.off,
}) => style == LookStyle.circus
    ? buildQuizmoTheme(brightness, vision: vision)
    : memeLookTheme(brightness, style: style, app: true, vision: vision);
