/// The look of the Meme-Party (#116): not the circus, but one of several
/// styles the host picks (`LookStyle`): a sticker wall, a group chat, an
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

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../common/app_look.dart';
import '../common/quiz_design_theme.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import 'meme_skin.dart';
import 'skins/arcade_skin.dart';
import 'skins/chat_skin.dart';
import 'skins/circus_skin.dart';
import 'skins/comic_skin.dart';
import 'skins/desktop_skin.dart';
import 'skins/gallery_skin.dart';
import 'skins/newspaper_skin.dart';
import 'skins/polaroid_skin.dart';
import 'skins/sticker_skin.dart';
import 'skins/vhs_skin.dart';

export 'meme_skin.dart' show MemeFxKind, MemeSkin;

/// The skin that draws [style].
MemeSkin memeSkinFor(LookStyle style) => switch (style) {
  LookStyle.circus => const CircusSkin(),
  LookStyle.stickers => const StickerSkin(),
  LookStyle.chat => const ChatSkin(),
  LookStyle.arcade => const ArcadeSkin(),
  LookStyle.desktop => const DesktopSkin(),
  LookStyle.gallery => const GallerySkin(),
  LookStyle.newspaper => const NewspaperSkin(),
  LookStyle.comic => const ComicSkin(),
  LookStyle.polaroid => const PolaroidSkin(),
  LookStyle.vhs => const VhsSkin(),
};

/// The skin of the look [context] stands in; the gallery outside of one.
MemeSkin memeSkinOf(BuildContext context) =>
    Theme.of(context).extension<MemeSkinData>()?.skin ?? const GallerySkin();

/// The Meme-Party theme of [style] for [brightness], with the colours and
/// the font of [design] where the quiz sets them.
ThemeData memeLookTheme(
  Brightness brightness, {
  LookStyle style = LookStyle.gallery,
  QuizDesign design = QuizDesign.none,
  bool app = false,
  ColorVision vision = ColorVision.off,
}) => _themes.of((
  brightness,
  style,
  design.backgroundColor,
  design.accentColor,
  design.font,
  app,
  vision,
), () => _memeLookTheme(brightness, style, design, app, vision));

final _themes = ThemeMemory();

ThemeData _memeLookTheme(
  Brightness brightness,
  LookStyle style,
  QuizDesign design,
  bool app,
  ColorVision vision,
) {
  final skin = memeSkinFor(style);
  final background = design.backgroundColor;
  final effective = background != null
      ? (prefersLightText(background) ? Brightness.dark : Brightness.light)
      : skin.fixedBrightness ?? brightness;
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
      // The grounds of the styles are darker than the paper of the app.
      : QuizmoColors.light.copyWith(
          success: const Color(0xFF125C31),
          warning: const Color(0xFF6B4500),
        );
  var theme = skin.finish(
    buildQuizmoTheme(
      effective,
      scheme: scheme,
      plain: skin.plainType,
      vision: vision,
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
    extensions: [
      ...theme.extensions.values,
      MemeSkinData(skin, app: app),
    ],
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
    this.style,
    this.design = QuizDesign.none,
    super.key,
  });

  /// The style of the party; `null` where no party runs (the meme library):
  /// the style of the app ([AppLook], #162).
  final LookStyle? style;

  /// The design of the quiz on stage; its accent, background and font win
  /// over the style's own.
  final QuizDesign design;

  /// The screen.
  final Widget child;

  /// Whether [context] already stands in the look of a party, a session or
  /// the meme library (the style of the app alone does not count).
  static bool active(BuildContext context) =>
      !QuizmoColors.of(context).decorated &&
      !(Theme.of(context).extension<MemeSkinData>()?.app ?? false);

  @override
  Widget build(BuildContext context) {
    if (active(context)) return child;
    final theme = memeLookTheme(
      AppLook.brightnessOf(context),
      style: style ?? AppLook.styleOf(context),
      vision: AppLook.visionOf(context),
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
  Widget build(BuildContext context) {
    final urgent = seconds <= urgentSeconds;
    // Each of the last seconds knocks once.
    return _MemePulse(
      trigger: seconds,
      active: urgent && seconds > 0,
      child: memeSkinOf(context).clock(
        context,
        seconds: seconds,
        total: total,
        urgent: urgent,
        scale: scale,
      ),
    );
  }
}

/// Lets [child] swell once whenever [trigger] changes while [active].
class _MemePulse extends StatefulWidget {
  const _MemePulse({
    required this.trigger,
    required this.active,
    required this.child,
  });

  final Object? trigger;
  final bool active;
  final Widget child;

  @override
  State<_MemePulse> createState() => _MemePulseState();
}

class _MemePulseState extends State<_MemePulse>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    value: 1,
  );

  @override
  void didUpdateWidget(_MemePulse oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.active || oldWidget.trigger == widget.trigger) return;
    final duration = QuizmoMotion.of(
      context,
      const Duration(milliseconds: 340),
    );
    if (duration == Duration.zero) return;
    _controller
      ..duration = duration
      ..forward(from: 0);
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
    builder: (context, child) => Transform.scale(
      scale: 1 + 0.07 * math.sin(_controller.value * math.pi),
      child: child,
    ),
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
/// whenever [trigger] changes. With a [delay] it stays away that long first
/// (a reveal one after the other). Stands still afterwards and skips the
/// motion, and the wait, when the device asks for reduced motion.
class MemeEntrance extends StatefulWidget {
  /// Animates the arrival of [child].
  const MemeEntrance({
    required this.child,
    this.trigger,
    this.delay = Duration.zero,
    super.key,
  });

  /// What arrives.
  final Widget child;

  /// A new value plays the arrival again (the next meme, the next count).
  final Object? trigger;

  /// How long [child] stays hidden before it arrives.
  final Duration delay;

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

  /// The share of the run that is waiting.
  double _wait = 0;

  void _play() {
    final enter = QuizmoMotion.of(context, memeSkinOf(context).enterDuration);
    if (enter == Duration.zero) {
      _controller.value = 1;
      return;
    }
    final total = widget.delay + enter;
    _wait = widget.delay.inMicroseconds / total.inMicroseconds;
    _controller
      ..duration = total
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
    builder: (context, child) {
      final value = _controller.value;
      final waiting = value < 1 && value <= _wait;
      final t = value >= 1
          ? 1.0
          : ((value - _wait) / (1 - _wait)).clamp(0.0, 1.0);
      // Always through the skin, also at rest: the tree keeps its shape, so
      // the child keeps its state when the arrival ends.
      return Opacity(
        opacity: waiting ? 0 : 1,
        child: memeSkinOf(context).enter(context, t, child!),
      );
    },
  );
}

/// Plays the style's effect of [kind] over [child] (stickers, reactions,
/// sparks, pop-up windows) whenever [trigger] changes, and with
/// [playOnAppear] once when it first appears, after [delay]. One shot,
/// drawn above the child, never in the way of a tap, invisible to screen
/// readers.
class MemeFx extends StatefulWidget {
  /// Plays effects over [child].
  const MemeFx({
    required this.child,
    required this.kind,
    this.trigger,
    this.playOnAppear = false,
    this.delay = Duration.zero,
    super.key,
  });

  final Widget child;
  final MemeFxKind kind;

  /// A new value plays the effect.
  final Object? trigger;

  /// Whether the effect also plays when the widget first appears (a win).
  final bool playOnAppear;

  /// How long the effect waits before it starts.
  final Duration delay;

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
  double _wait = 0;

  void _play() {
    final fx = QuizmoMotion.of(
      context,
      memeSkinOf(context).fxDuration(widget.kind),
    );
    if (fx == Duration.zero) return;
    final total = widget.delay + fx;
    _seed += 17;
    _wait = widget.delay.inMicroseconds / total.inMicroseconds;
    _controller
      ..duration = total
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
      wait: _wait,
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
    required this.wait,
    required this.skin,
    required this.kind,
    required this.scheme,
    required this.seed,
  }) : super(repaint: progress);

  final Animation<double> progress;
  final double wait;
  final MemeSkin skin;
  final MemeFxKind kind;
  final ColorScheme scheme;
  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    final value = progress.value;
    if (value >= 1 || value <= wait || size.isEmpty) return;
    final t = (value - wait) / (1 - wait);
    skin.paintFx(canvas, size, t: t, kind: kind, scheme: scheme, seed: seed);
  }

  @override
  bool shouldRepaint(_FxPainter oldDelegate) =>
      wait != oldDelegate.wait ||
      skin != oldDelegate.skin ||
      kind != oldDelegate.kind ||
      scheme != oldDelegate.scheme ||
      seed != oldDelegate.seed;

  @override
  bool? hitTest(Offset position) => false;
}

/// Counts up to [value] once when it appears (points rolling in), after
/// [delay], and builds with the number on the way. Shows [value] at once
/// with reduced motion.
class MemeCountUp extends StatelessWidget {
  /// Counts up to [value].
  const MemeCountUp({
    required this.value,
    required this.builder,
    this.delay = Duration.zero,
    super.key,
  });

  final int value;

  /// How long the count stays at zero first.
  final Duration delay;

  /// Draws the number.
  final Widget Function(BuildContext context, int value) builder;

  @override
  Widget build(BuildContext context) {
    final count = QuizmoMotion.of(context, const Duration(milliseconds: 1100));
    final total = count == Duration.zero ? count : delay + count;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: value.toDouble()),
      duration: total,
      curve: total == Duration.zero
          ? Curves.linear
          : Interval(
              delay.inMicroseconds / total.inMicroseconds,
              1,
              curve: Curves.easeOutCubic,
            ),
      builder: (context, shown, _) => builder(context, shown.round()),
    );
  }
}

/// A style in the host's picker: a small meme in the frame and on the
/// ground of [style], with its name. Shows what the party will look like
/// before anybody sees it.
class LookStylePreview extends StatelessWidget {
  /// Creates the card of [style].
  const LookStylePreview({
    required this.style,
    required this.selected,
    required this.onTap,
    super.key,
  });

  final LookStyle style;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final outer = Theme.of(context).colorScheme;
    final skin = memeSkinFor(style);
    final name = context.tr(skin.label);
    final corners = BorderRadius.circular(QuizmoRadius.md);
    return Semantics(
      button: true,
      selected: selected,
      label: name,
      excludeSemantics: true,
      child: Theme(
        data: memeLookTheme(
          AppLook.brightnessOf(context),
          style: style,
          vision: AppLook.visionOf(context),
        ),
        child: Builder(
          builder: (context) {
            final theme = Theme.of(context);
            final scheme = theme.colorScheme;
            return Container(
              width: 136,
              foregroundDecoration: BoxDecoration(
                borderRadius: corners,
                border: Border.all(
                  color: selected ? outer.primary : outer.outlineVariant,
                  width: selected ? 3 : 1,
                ),
              ),
              child: Material(
                color: scheme.surface,
                borderRadius: corners,
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: onTap,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        height: 92,
                        child: ClipRect(
                          child: skin.backdrop(
                            context,
                            Center(
                              child: SizedBox(
                                width: 84,
                                child: skin.frame(
                                  context,
                                  const _MiniMeme(),
                                  seed: 2,
                                  highlight: selected,
                                  scale: 0.55,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      ColoredBox(
                        color: scheme.surfaceContainerHigh,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: QuizmoSpace.sm,
                            vertical: 6,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                selected ? Icons.check_circle : skin.icon,
                                size: 16,
                                color: selected
                                    ? scheme.primary
                                    : scheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontFamily: QuizmoFonts.body,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: scheme.onSurface,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// A stand-in for a meme: a picture with a caption above and below.
class _MiniMeme extends StatelessWidget {
  const _MiniMeme();

  @override
  Widget build(BuildContext context) => AspectRatio(
    aspectRatio: 4 / 3,
    child: DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF5B7CFA), Color(0xFFB65BD8), Color(0xFFFF8A5B)],
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(5),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final width in const [0.8, 0.6])
              FractionallySizedBox(
                widthFactor: width,
                child: Container(
                  height: 5,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

/// The styles to choose from (#149): a card per style, [selected] marked;
/// with [hostLabel] a first chip "follow the host" stands for `null`.
class LookStylePicker extends StatelessWidget {
  /// Creates the picker.
  const LookStylePicker({
    required this.selected,
    required this.onChanged,
    this.hostLabel,
    this.keyPrefix = 'look-style',
    super.key,
  });

  final LookStyle? selected;
  final ValueChanged<LookStyle?> onChanged;

  /// Name of the "follow the host" choice; none when `null`.
  final String? hostLabel;

  /// Keys of the cards: `<prefix>-<style>` and `<prefix>-host`.
  final String keyPrefix;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: QuizmoSpace.sm,
    runSpacing: QuizmoSpace.sm,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      if (hostLabel case final label?)
        ChoiceChip(
          key: ValueKey('$keyPrefix-host'),
          avatar: const Icon(Icons.cast_connected, size: 18),
          label: Text(label),
          selected: selected == null,
          onSelected: (_) => onChanged(null),
        ),
      for (final style in LookStyle.values)
        LookStylePreview(
          key: ValueKey('$keyPrefix-${style.name}'),
          style: style,
          selected: selected == style,
          onTap: () => onChanged(style),
        ),
    ],
  );
}
