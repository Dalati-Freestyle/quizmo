/// The look of the Meme-Party (#116): not the circus, but one of several
/// styles the host picks (`MemeStyle`): a sticker wall, a group chat, an
/// arcade, an old desktop or a quiet gallery.
///
/// A style is a theme plus a [MemeSkin] (`meme_skin.dart`, `skins/`). The
/// views never ask which one is on. They read `colorScheme`, [QuizmoColors]
/// and the spacing tokens as everywhere, and build from the blocks below
/// ([MemeClock], [MemeHighlight], [MemeProgressDots], [MemeBackdrop],
/// [MemeEntrance], [MemeFx], [MemeCountUp]), which hand the drawing and the
/// motion to the skin in the theme.
///
/// No style paints the circus decoration ([QuizmoColors.decorated] is off,
/// so the blocks of `circus.dart` stay plain wherever a shared screen still
/// uses them). A quiz design (#97) wins where it says something: its accent
/// replaces the style's, its background the ground, its font the face.
library;

import 'package:flutter/material.dart';

import '../../core/models/models.dart';
import '../common/quiz_design_theme.dart';
import '../common/quizmo_theme.dart';
import 'meme_skin.dart';
import 'skins/arcade_skin.dart';
import 'skins/chat_skin.dart';
import 'skins/desktop_skin.dart';
import 'skins/gallery_skin.dart';
import 'skins/sticker_skin.dart';

export 'meme_skin.dart' show MemeFxKind, MemeSkin;

/// The skin that draws [style].
MemeSkin memeSkinFor(MemeStyle style) => switch (style) {
  MemeStyle.stickers => const StickerSkin(),
  MemeStyle.chat => const ChatSkin(),
  MemeStyle.arcade => const ArcadeSkin(),
  MemeStyle.desktop => const DesktopSkin(),
  MemeStyle.gallery => const GallerySkin(),
};

/// The skin of the look [context] stands in; the gallery outside of one.
MemeSkin memeSkinOf(BuildContext context) =>
    Theme.of(context).extension<MemeSkinData>()?.skin ?? const GallerySkin();

/// The Meme-Party theme of [style] for [brightness], with the colours and
/// the font of [design] where the quiz sets them.
ThemeData memeLookTheme(
  Brightness brightness, {
  MemeStyle style = MemeStyle.gallery,
  QuizDesign design = QuizDesign.none,
}) {
  final skin = memeSkinFor(style);
  final background = design.backgroundColor;
  final effective = background != null
      ? (prefersLightText(background) ? Brightness.dark : Brightness.light)
      : skin.alwaysDark
      ? Brightness.dark
      : brightness;
  var scheme = skin.scheme(effective);
  if (design.accentColor case final accent?) {
    final seeded = ColorScheme.fromSeed(
      seedColor: Color(0xFF000000 | accent),
      brightness: effective,
    );
    scheme = scheme.copyWith(
      primary: Color(0xFF000000 | accent),
      onPrimary: prefersLightText(accent) ? Colors.white : Colors.black,
      primaryContainer: seeded.primaryContainer,
      onPrimaryContainer: seeded.onPrimaryContainer,
    );
  }
  if (background != null) {
    scheme = scheme.copyWith(
      surface: Color(0xFF000000 | background),
      onSurface: prefersLightText(background) ? Colors.white : Colors.black,
    );
  }
  final semantic = effective == Brightness.dark
      ? QuizmoColors.dark
      : QuizmoColors.light;
  var theme = skin.finish(
    buildQuizmoTheme(
      effective,
      scheme: scheme,
      plain: skin.plainType,
      colors: semantic.copyWith(
        // What the circus lights in gold is lit in the accent here.
        marquee: scheme.primary,
        onMarquee: scheme.onPrimary,
        stageGlow: scheme.primary,
        decorated: false,
      ),
    ),
  );
  theme = theme.copyWith(
    extensions: [...theme.extensions.values, MemeSkinData(skin)],
  );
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

/// Puts [child] into the Meme-Party look of [style].
///
/// Wrap whole screens (a pushed page does not inherit the theme of the page
/// it came from). Inside a look it does nothing, so views may wrap themselves
/// without asking who did before; the outermost look decides the style.
class MemeLook extends StatelessWidget {
  /// Applies the look to [child].
  const MemeLook({
    required this.child,
    this.style = MemeStyle.gallery,
    this.design = QuizDesign.none,
    super.key,
  });

  /// The style of the party; the quiet gallery where no party runs (the
  /// meme library).
  final MemeStyle style;

  /// The design of the quiz on stage; its accent, background and font win
  /// over the style's own.
  final QuizDesign design;

  /// The screen.
  final Widget child;

  /// Whether [context] already stands in the look.
  static bool active(BuildContext context) =>
      !QuizmoColors.of(context).decorated;

  @override
  Widget build(BuildContext context) {
    if (active(context)) return child;
    final theme = memeLookTheme(
      Theme.of(context).brightness,
      style: style,
      design: design,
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
        child: child,
      ),
    );
  }
}

/// A small line above a title: which round, which part. Capitals with wide
/// tracking, quiet colour.
class MemeOverline extends StatelessWidget {
  /// Creates the line.
  const MemeOverline(this.text, {this.size = 12, this.color, super.key});

  final String text;

  /// Font size; the TV uses a much larger one.
  final double size;

  /// Text colour, `onSurfaceVariant` by default.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      text.toUpperCase(),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.labelLarge?.copyWith(
        fontSize: size,
        height: 1.3,
        fontWeight: FontWeight.w700,
        letterSpacing: size * 0.12,
        color: color ?? theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}

/// The ground of a party screen in the style's manner (a pinboard, scan
/// lines, a desktop pattern); nothing in the quiet styles.
class MemeBackdrop extends StatelessWidget {
  /// Paints the ground behind [child].
  const MemeBackdrop({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      memeSkinOf(context).backdrop(context, child);
}

/// The clock of a phase the way the style draws it (a line, a strip of
/// tape, an energy bar, a loading bar) with the time at its end. The last
/// five seconds turn rose; the time is the text alternative of the bar.
class MemeClock extends StatelessWidget {
  /// Creates the clock for [seconds] left of [total] (0: no bar).
  const MemeClock({
    required this.seconds,
    required this.total,
    this.scale = 1,
    super.key,
  });

  /// Whole seconds left.
  final int seconds;

  /// Length of the phase in seconds; 0 hides the bar.
  final int total;

  /// Size factor: 1 on a phone and the host panel, about 2.5 on the TV.
  final double scale;

  /// From when the clock is urgent.
  static const int urgentSeconds = 5;

  @override
  Widget build(BuildContext context) => memeSkinOf(context).clock(
    context,
    seconds: seconds,
    total: total,
    urgent: seconds <= urgentSeconds,
    scale: scale,
  );
}

/// A meme in the frame of the style, marked as the one that matters right
/// now (the winner, the own meme on stage).
class MemeHighlight extends StatelessWidget {
  /// Highlights [child].
  const MemeHighlight({
    required this.child,
    this.scale = 1,
    this.seed = 0,
    super.key,
  });

  final Widget child;

  /// Size factor of the frame (TV).
  final double scale;

  /// Keeps what differs between frames stable (see [MemeSkin.frame]).
  final int seed;

  @override
  Widget build(BuildContext context) =>
      memeSkinOf(context)
          .frame(context, child, seed: seed, highlight: true, scale: scale);
}

/// How many of a group are done, one mark each. Says the same as a counter
/// next to it; decoration for screen readers.
class MemeProgressDots extends StatelessWidget {
  /// Creates [total] marks, [done] of them filled.
  const MemeProgressDots({
    required this.done,
    required this.total,
    this.scale = 1,
    super.key,
  });

  final int done;
  final int total;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final shown = total.clamp(0, 32);
    return ExcludeSemantics(
      child: memeSkinOf(context).progress(
        context,
        done: done.clamp(0, shown),
        total: shown,
        scale: scale,
      ),
    );
  }
}

/// Lets [child] arrive the way the style does it (slapped on, popped up,
/// slammed in, opened in steps): once when it first appears and again
/// whenever [trigger] changes. Stands still afterwards and skips the motion
/// when the device asks for reduced motion.
class MemeEntrance extends StatefulWidget {
  /// Animates the arrival of [child].
  const MemeEntrance({required this.child, this.trigger, super.key});

  /// What arrives.
  final Widget child;

  /// A new value plays the arrival again (the next meme, the next count).
  final Object? trigger;

  @override
  State<MemeEntrance> createState() => _MemeEntranceState();
}

class _MemeEntranceState extends State<MemeEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    value: 1,
  );
  bool _started = false;

  void _play() {
    final duration = QuizmoMotion.of(
      context,
      memeSkinOf(context).enterDuration,
    );
    if (duration == Duration.zero) {
      _controller.value = 1;
      return;
    }
    _controller
      ..duration = duration
      ..forward(from: 0);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _play();
    }
  }

  @override
  void didUpdateWidget(MemeEntrance oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.trigger != widget.trigger) _play();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    child: widget.child,
    // Always through the skin, also at rest: the tree keeps its shape, so
    // the child keeps its state when the arrival ends.
    builder: (context, child) =>
        memeSkinOf(context).enter(context, _controller.value, child!),
  );
}

/// Plays the style's effect of [kind] over [child] (stickers, reactions,
/// sparks, pop-up windows) whenever [trigger] changes, and with
/// [playOnAppear] once when it first appears. One shot, drawn above the
/// child, never in the way of a tap, invisible to screen readers.
class MemeFx extends StatefulWidget {
  /// Plays effects over [child].
  const MemeFx({
    required this.child,
    required this.kind,
    this.trigger,
    this.playOnAppear = false,
    super.key,
  });

  final Widget child;
  final MemeFxKind kind;

  /// A new value plays the effect.
  final Object? trigger;

  /// Whether the effect also plays when the widget first appears (a win).
  final bool playOnAppear;

  @override
  State<MemeFx> createState() => _MemeFxState();
}

class _MemeFxState extends State<MemeFx> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    value: 1,
  );
  bool _started = false;
  int _seed = 0;

  void _play() {
    final duration = QuizmoMotion.of(
      context,
      memeSkinOf(context).fxDuration(widget.kind),
    );
    if (duration == Duration.zero) return;
    _seed += 17;
    _controller
      ..duration = duration
      ..forward(from: 0);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      if (widget.playOnAppear) _play();
    }
  }

  @override
  void didUpdateWidget(MemeFx oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.trigger != widget.trigger) _play();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    foregroundPainter: _FxPainter(
      progress: _controller,
      skin: memeSkinOf(context),
      kind: widget.kind,
      scheme: Theme.of(context).colorScheme,
      seed: _seed,
    ),
    child: widget.child,
  );
}

class _FxPainter extends CustomPainter {
  _FxPainter({
    required this.progress,
    required this.skin,
    required this.kind,
    required this.scheme,
    required this.seed,
  }) : super(repaint: progress);

  final Animation<double> progress;
  final MemeSkin skin;
  final MemeFxKind kind;
  final ColorScheme scheme;
  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    final t = progress.value;
    if (t >= 1 || size.isEmpty) return;
    skin.paintFx(canvas, size, t: t, kind: kind, scheme: scheme, seed: seed);
  }

  @override
  bool shouldRepaint(_FxPainter oldDelegate) =>
      skin != oldDelegate.skin ||
      kind != oldDelegate.kind ||
      scheme != oldDelegate.scheme ||
      seed != oldDelegate.seed;

  @override
  bool? hitTest(Offset position) => false;
}

/// Counts up to [value] once when it appears (points rolling in) and builds
/// with the number on the way. Shows [value] at once with reduced motion.
class MemeCountUp extends StatelessWidget {
  /// Counts up to [value].
  const MemeCountUp({required this.value, required this.builder, super.key});

  final int value;

  /// Draws the number.
  final Widget Function(BuildContext context, int value) builder;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: value.toDouble()),
    duration: QuizmoMotion.of(context, const Duration(milliseconds: 1100)),
    curve: Curves.easeOutCubic,
    builder: (context, shown, _) => builder(context, shown.round()),
  );
}
