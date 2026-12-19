/// The look of a quiz on the TV and the player devices (#97, quiz schema 26):
/// logo, accent colour, background colour and a system font.
library;

import 'dart:math' as math;

import 'package:equatable/equatable.dart';

import 'json.dart';
import 'media_attachment.dart';
import 'color_vision.dart';
import 'team_color.dart';

/// A font family every platform ships with, so Quizmo bundles no font files
/// (and no font licences). Browsers that cannot reach a system font fall back
/// to the standard font.
enum QuizFont {
  /// The app's normal font.
  standard('Standard'),

  /// A serif face (Georgia, Times, Noto Serif).
  serif('Serif'),

  /// A monospaced face (Consolas, Courier, Roboto Mono).
  monospace('Schreibmaschine');

  const QuizFont(this.labelKey);

  /// Message key of the display name.
  final String labelKey;

  /// The font named [name], or `null`.
  static QuizFont? byName(String name) =>
      values.where((font) => font.name == name).firstOrNull;
}

/// Minimum contrast between the accent colour and the background, the rule
/// for buttons and other non-text elements (WCAG 1.4.11).
const minimumAccentContrast = 3.0;

/// Below this contrast a team colour is hard to tell from the background.
const minimumTeamContrast = 1.5;

/// The relative luminance of the 24 bit colour [rgb] (WCAG 2.x).
double relativeLuminance(int rgb) {
  double channel(int shift) {
    final value = ((rgb >> shift) & 0xFF) / 255;
    return value <= 0.03928
        ? value / 12.92
        : math.pow((value + 0.055) / 1.055, 2.4).toDouble();
  }

  return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0);
}

/// The contrast ratio of two colours, between 1 and 21.
double contrastRatio(int a, int b) {
  final first = relativeLuminance(a);
  final second = relativeLuminance(b);
  final light = math.max(first, second);
  final dark = math.min(first, second);
  return (light + 0.05) / (dark + 0.05);
}

/// Whether text on [background] should be light (white) rather than dark.
bool prefersLightText(int background) =>
    contrastRatio(background, 0xFFFFFF) >= contrastRatio(background, 0x000000);

/// One readability problem of a [QuizDesign]; the editor shows it as a
/// warning, the design stays valid.
sealed class DesignWarning extends Equatable {
  const DesignWarning(this.ratio);

  /// The measured contrast ratio.
  final double ratio;

  @override
  List<Object?> get props => [ratio];
}

/// Buttons in the accent colour hardly stand out from the background.
final class LowAccentContrast extends DesignWarning {
  /// Creates the warning.
  const LowAccentContrast(super.ratio);
}

/// A team colour is hard to tell from the background.
final class LowTeamContrast extends DesignWarning {
  /// Creates the warning for [color].
  const LowTeamContrast(this.color, super.ratio);

  /// The affected palette colour.
  final TeamColor color;

  @override
  List<Object?> get props => [color, ratio];
}

/// With [vision] (#163) the accent looks like a team colour.
final class AccentLikeTeamColor extends DesignWarning {
  /// Creates the warning; [ratio] is the distance of the colours.
  const AccentLikeTeamColor(this.vision, this.color, super.ratio);

  final ColorVision vision;

  /// The nearest palette colour.
  final TeamColor color;

  @override
  List<Object?> get props => [vision, color, ratio];
}

/// Logo, colours and font of a quiz. The empty design keeps the normal
/// Quizmo look.
final class QuizDesign extends Equatable {
  /// Creates a design.
  const QuizDesign({
    this.logo,
    this.accentColor,
    this.backgroundColor,
    this.font = QuizFont.standard,
  });

  /// Restores a design from [json].
  factory QuizDesign.fromJson(JsonMap json) {
    final design = QuizDesign(
      logo: switch (json.readObjectOrNull('logo')) {
        final JsonMap value => MediaAsset.fromJson(value),
        null => null,
      },
      accentColor: _readColor(json, 'accentColor'),
      backgroundColor: _readColor(json, 'backgroundColor'),
      font: switch (json.readStringOrNull('font')) {
        null => QuizFont.standard,
        final name =>
          QuizFont.byName(name) ??
              (throw JsonContractException('Unbekannte Schriftart "$name".')),
      },
    );
    final errors = design.validationErrors;
    if (errors.isNotEmpty) throw JsonContractException(errors.join(' '));
    return design;
  }

  /// The normal Quizmo look.
  static const none = QuizDesign();

  /// Picture shown in the TV lobby, in a corner of the TV during the game,
  /// on the winner page, in the player's app bar and in the protocol PDF.
  final MediaAsset? logo;

  /// 24 bit RGB accent colour (buttons, highlights), `null` = Quizmo blue.
  final int? accentColor;

  /// 24 bit RGB background colour, `null` = the normal dark background.
  final int? backgroundColor;

  /// Font of TV and player views.
  final QuizFont font;

  /// Whether this design changes nothing.
  bool get isDefault =>
      logo == null &&
      accentColor == null &&
      backgroundColor == null &&
      font == QuizFont.standard;

  /// Problems that make the design invalid; empty when it is valid.
  List<String> get validationErrors => [
    if (logo case final logo? when !logo.mimeType.startsWith('image/'))
      'Das Logo muss ein Bild sein.',
    for (final color in [accentColor, backgroundColor])
      if (color != null && (color < 0 || color > 0xFFFFFF))
        'Ungültige Designfarbe.',
  ];

  /// Readability problems against the background (or the normal dark
  /// background when none is set). Text itself always picks black or white
  /// ([prefersLightText]), which keeps at least 4.5:1 on any background.
  List<DesignWarning> get warnings {
    final background = backgroundColor ?? defaultBackground;
    final accentRatio = accentColor == null
        ? null
        : contrastRatio(background, accentColor!);
    return [
      if (accentRatio != null && accentRatio < minimumAccentContrast)
        LowAccentContrast(accentRatio),
      if (backgroundColor != null)
        for (final color in TeamColor.values)
          if (contrastRatio(background, color.argb & 0xFFFFFF) case final ratio
              when ratio < minimumTeamContrast)
            LowTeamContrast(color, ratio),
      if (accentColor case final accent?)
        for (final vision in ColorVision.values)
          if (vision != ColorVision.off) ?_likeTeamColor(vision, accent),
    ];
  }

  /// Below this distance two colours look the same at a glance.
  static const minimumColorDistance = 6.0;

  static AccentLikeTeamColor? _likeTeamColor(ColorVision vision, int accent) {
    final (color, distance) = [
      for (final color in TeamColor.values)
        (color, vision.distance(accent, vision.paint(color))),
    ].reduce((a, b) => a.$2 <= b.$2 ? a : b);
    return distance < minimumColorDistance
        ? AccentLikeTeamColor(vision, color, distance)
        : null;
  }

  /// The normal dark background of Quizmo, used for the checks when no
  /// background is set.
  static const defaultBackground = 0x131318;

  /// Returns a copy with selected fields replaced; pass `clearLogo`,
  /// `clearAccent` or `clearBackground` to remove a value.
  QuizDesign copyWith({
    MediaAsset? logo,
    bool clearLogo = false,
    int? accentColor,
    bool clearAccent = false,
    int? backgroundColor,
    bool clearBackground = false,
    QuizFont? font,
  }) => QuizDesign(
    logo: clearLogo ? null : logo ?? this.logo,
    accentColor: clearAccent ? null : accentColor ?? this.accentColor,
    backgroundColor: clearBackground
        ? null
        : backgroundColor ?? this.backgroundColor,
    font: font ?? this.font,
  );

  /// The design as guests receive it: the logo only as a reference (with its
  /// aspect ratio), its bytes come from the media route.
  QuizDesign forGuests() => switch (logo) {
    null => this,
    final logo => copyWith(
      logo: MediaAsset(
        id: logo.id,
        mimeType: logo.mimeType,
        sentAspectRatio: logo.aspectRatio,
      ),
    ),
  };

  /// Serializes the design; [includeData] embeds the logo bytes. A logo
  /// without bytes ([forGuests]) keeps its aspect ratio.
  JsonMap toJson({bool includeData = true}) => {
    if (logo case final logo?)
      'logo': {
        ...logo.toJson(includeData: includeData),
        if (!logo.hasData && logo.sentAspectRatio != null)
          'aspectRatio': logo.sentAspectRatio,
      },
    if (accentColor case final color?) 'accentColor': colorToHex(color),
    if (backgroundColor case final color?) 'backgroundColor': colorToHex(color),
    if (font != QuizFont.standard) 'font': font.name,
  };

  @override
  List<Object?> get props => [logo, accentColor, backgroundColor, font];
}

/// `#RRGGBB` of a 24 bit colour.
String colorToHex(int rgb) =>
    '#${(rgb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

/// The 24 bit colour of `#RRGGBB` (or `RRGGBB`), `null` when [text] is not
/// one.
int? colorFromHex(String text) {
  final match = RegExp(r'^#?([0-9a-fA-F]{6})$').firstMatch(text.trim());
  return match == null ? null : int.parse(match.group(1)!, radix: 16);
}

int? _readColor(JsonMap json, String key) => switch (json[key]) {
  null => null,
  final String text =>
    colorFromHex(text) ??
        (throw JsonContractException('"$key" muss "#RRGGBB" sein.')),
  _ => throw JsonContractException('"$key" muss "#RRGGBB" sein.'),
};
