/// What a Meme-Party style (`LookStyle`) is made of: a palette, the frame
/// around a meme, the clock, the progress row, how things arrive and what
/// flies when somebody votes or wins.
///
/// One [MemeSkin] per style (`skins/`). The views never ask which style is
/// on: they use the widgets of `meme_look.dart`, which hand the drawing to
/// the skin found in the theme ([MemeSkinData]).
///
/// Motion rules for every skin: nothing loops. An arrival, a vote and a win
/// each play once for a second or two and then stand still, so the TV does
/// not burn frames unattended and `pumpAndSettle` returns. With reduced
/// motion the widgets skip straight to the end state.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';

/// Why something flies across a meme.
enum MemeFxKind {
  /// A rating came in.
  vote,

  /// The best meme of the round is shown.
  winner,
}

/// The skin of the party in the theme, so every widget below a `MemeLook`
/// finds it without being handed it.
@immutable
class MemeSkinData extends ThemeExtension<MemeSkinData> {
  /// Puts [skin] into a theme.
  const MemeSkinData(this.skin, {this.app = false});

  final MemeSkin skin;

  /// Whether this is the look of the app around a game (#162): palette and
  /// type only, and a session's look still replaces it.
  final bool app;

  @override
  MemeSkinData copyWith({MemeSkin? skin}) =>
      MemeSkinData(skin ?? this.skin, app: app);

  @override
  MemeSkinData lerp(MemeSkinData? other, double t) =>
      other == null || t < 0.5 ? this : other;
}

/// The drawing and the motion of one style.
abstract base class MemeSkin {
  /// Skins hold no state.
  const MemeSkin();

  /// The style this skin draws.
  LookStyle get style;

  /// Name for the host's picker (a message key, German).
  String get label;

  /// Icon for the host's picker.
  IconData get icon;

  /// The palette for [brightness].
  ColorScheme scheme(Brightness brightness);

  /// The brightness of a skin that only exists in one (an arcade is dark,
  /// a newspaper light); `null` follows the device. A quiz design's
  /// background still wins.
  Brightness? get fixedBrightness => null;

  /// Whether headlines use the body face (true) or the display and poster
  /// faces of the app (false).
  bool get plainType => true;

  /// Last touches on the finished theme (corners, edges, type).
  ThemeData finish(ThemeData theme) => theme;

  /// The ground behind a screen of the party.
  Widget backdrop(BuildContext context, Widget child) => child;

  /// A meme (or anything else worth a frame) the way this style shows it.
  ///
  /// [seed] keeps things that differ from frame to frame (a tilt, a file
  /// name) the same on every rebuild; [highlight] marks the winner or the
  /// own meme; [scale] is 1 on a phone and about 2 on the TV.
  Widget frame(
    BuildContext context,
    Widget child, {
    int seed = 0,
    bool highlight = false,
    double scale = 1,
  });

  /// The clock of a phase: [seconds] left of [total] (0: no limit, only the
  /// time is shown).
  Widget clock(
    BuildContext context, {
    required int seconds,
    required int total,
    required bool urgent,
    double scale = 1,
  });

  /// [done] of [total] players are finished.
  Widget progress(
    BuildContext context, {
    required int done,
    required int total,
    double scale = 1,
  });

  /// How long an arrival takes.
  Duration get enterDuration => const Duration(milliseconds: 420);

  /// [child] at [t] (0 to 1, linear) of its arrival.
  Widget enter(BuildContext context, double t, Widget child);

  /// How long the effect of [kind] plays.
  Duration fxDuration(MemeFxKind kind) => kind == MemeFxKind.winner
      ? const Duration(milliseconds: 1800)
      : const Duration(milliseconds: 1100);

  /// Paints the effect of [kind] at [t] (0 to 1, linear) over an area of
  /// [size]. [seed] changes with every trigger.
  void paintFx(
    Canvas canvas,
    Size size, {
    required double t,
    required MemeFxKind kind,
    required ColorScheme scheme,
    required int seed,
  });
}

/// A time as `m:ss`.
String memeClockText(int seconds) =>
    '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';

/// A number between 0 and 1 that is always the same for [seed] and [salt].
double memeNoise(int seed, [int salt = 0]) {
  var x = (seed * 0x9E3779B1 + salt * 0x85EBCA6B) & 0x7FFFFFFF;
  x ^= x >> 15;
  x = (x * 0x2C1B3C6D) & 0x7FFFFFFF;
  x ^= x >> 12;
  return (x % 100000) / 100000;
}

/// [t] squeezed into the part between [from] and [to], 0 before and 1
/// after, eased with [curve].
double memePart(
  double t,
  double from,
  double to, [
  Curve curve = Curves.linear,
]) => curve.transform(((t - from) / (to - from)).clamp(0.0, 1.0));

/// A five-pointed star around [centre].
Path memeStar(Offset centre, double radius, [double turn = 0]) {
  final path = Path();
  for (var index = 0; index < 10; index++) {
    final r = index.isEven ? radius : radius * 0.45;
    final angle = turn - math.pi / 2 + index * math.pi / 5;
    final point = centre + Offset(math.cos(angle), math.sin(angle)) * r;
    index == 0
        ? path.moveTo(point.dx, point.dy)
        : path.lineTo(point.dx, point.dy);
  }
  return path..close();
}

/// A heart whose tip sits below [centre].
Path memeHeart(Offset centre, double size) {
  final s = size;
  return Path()
    ..moveTo(centre.dx, centre.dy + s * 0.9)
    ..cubicTo(
      centre.dx - s * 1.5,
      centre.dy - s * 0.1,
      centre.dx - s * 0.75,
      centre.dy - s * 1.2,
      centre.dx,
      centre.dy - s * 0.35,
    )
    ..cubicTo(
      centre.dx + s * 0.75,
      centre.dy - s * 1.2,
      centre.dx + s * 1.5,
      centre.dy - s * 0.1,
      centre.dx,
      centre.dy + s * 0.9,
    )
    ..close();
}

/// The time next to a clock: tabular figures, rose when [urgent].
class MemeClockTime extends StatelessWidget {
  /// Creates the time for [seconds].
  const MemeClockTime({
    required this.seconds,
    required this.urgent,
    this.scale = 1,
    this.style,
    this.color,
    super.key,
  });

  final int seconds;
  final bool urgent;
  final double scale;

  /// Replaces the title style of the theme (a skin's own face).
  final TextStyle? style;

  /// Colour while not urgent, `onSurface` by default.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      label: MaterialLocalizations.of(context).formatDecimal(seconds),
      child: ExcludeSemantics(
        child: Text(
          memeClockText(seconds),
          key: const ValueKey('meme-clock'),
          maxLines: 1,
          style: (style ?? theme.textTheme.titleMedium)?.copyWith(
            fontSize: 16 * scale,
            height: 1,
            fontWeight: FontWeight.w700,
            color: urgent ? scheme.error : (color ?? scheme.onSurface),
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

/// A palette from a handful of colours: the ground, the five steps of the
/// surface ladder (lowest to highest), ink, lines and two accents. Errors
/// are rose in every skin (the last seconds of a clock).
ColorScheme memeScheme({
  required Brightness brightness,
  required Color surface,
  required List<Color> ladder,
  required Color ink,
  required Color quiet,
  required Color line,
  required Color faintLine,
  required Color primary,
  required Color onPrimary,
  required Color primaryContainer,
  required Color onPrimaryContainer,
  Color? tertiary,
  Color? onTertiary,
  Color? tertiaryContainer,
  Color? onTertiaryContainer,
}) {
  assert(ladder.length == 5, 'lowest, low, container, high, highest');
  final dark = brightness == Brightness.dark;
  return ColorScheme.fromSeed(
    seedColor: primary,
    brightness: brightness,
  ).copyWith(
    surface: surface,
    surfaceDim: ladder[0],
    surfaceBright: ladder[4],
    surfaceContainerLowest: ladder[0],
    surfaceContainerLow: ladder[1],
    surfaceContainer: ladder[2],
    surfaceContainerHigh: ladder[3],
    surfaceContainerHighest: ladder[4],
    onSurface: ink,
    onSurfaceVariant: quiet,
    outline: line,
    outlineVariant: faintLine,
    primary: primary,
    onPrimary: onPrimary,
    primaryContainer: primaryContainer,
    onPrimaryContainer: onPrimaryContainer,
    secondary: quiet,
    onSecondary: surface,
    secondaryContainer: ladder[4],
    onSecondaryContainer: ink,
    tertiary: tertiary ?? primary,
    onTertiary: onTertiary ?? onPrimary,
    tertiaryContainer: tertiaryContainer ?? primaryContainer,
    onTertiaryContainer: onTertiaryContainer ?? onPrimaryContainer,
    error: dark ? const Color(0xFFFF8FA8) : const Color(0xFF9F1239),
    onError: dark ? const Color(0xFF3D0014) : const Color(0xFFFFFFFF),
    errorContainer: dark ? const Color(0xFF5E1230) : const Color(0xFFFFD9DF),
    onErrorContainer: dark ? const Color(0xFFFFD9E2) : const Color(0xFF40000F),
    inverseSurface: ink,
    onInverseSurface: surface,
    inversePrimary: primaryContainer,
    surfaceTint: Colors.transparent,
  );
}
