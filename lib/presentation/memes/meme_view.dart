/// Draws a meme (#116): the template from this device's meme library and
/// the texts in their boxes, fitted to the box size. Every device computes
/// the same layout relative to the picture, so a meme looks alike on the
/// player's phone, the TV and the host.
library;

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:video_player/video_player.dart';

import '../../core/net/meme_lan_store.dart';
import '../../core/models/models.dart';
import '../common/media_playback_source.dart';
import '../common/near_screen.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import 'meme_look.dart';
import 'meme_library_access.dart';
import 'meme_server_access.dart';

/// Family name of the bundled Roboto Bold (Apache 2.0, the protocol font).
const memeRobotoFamily = 'QuizmoMemeRoboto';

Future<void>? _memeFonts;

/// Loads the bundled meme font once; afterwards every fitted size is
/// measured again with it.
Future<void> ensureMemeFonts() => _memeFonts ??= () async {
  try {
    final loader = FontLoader(memeRobotoFamily)
      ..addFont(rootBundle.load('assets/fonts/protocol/Roboto-Bold.ttf'));
    await loader.load();
  } on Object {
    // Without the asset the platform's default font is used.
  }
  _fitCache.clear();
}();

/// The text style of [font]. Every family falls back to the bundled Roboto,
/// so a device without a system font still shows a clear, bold text.
/// Impact and Arial Black are heavy already: asking for an even bolder
/// weight would make the platform thicken them artificially and fill the
/// letters ("e" turning into blobs).
TextStyle memeTextStyle(MemeFont font) {
  final (families, weight) = switch (font) {
    MemeFont.roboto => (const [memeRobotoFamily], FontWeight.w700),
    MemeFont.impact => (const ['Impact', 'Anton'], FontWeight.w400),
    MemeFont.arial => (
      const ['Arial Black', 'Arial', 'Helvetica'],
      FontWeight.w400,
    ),
    MemeFont.serif => (const ['Georgia', 'Times New Roman'], FontWeight.w700),
  };
  return TextStyle(
    fontFamily: families.first,
    fontFamilyFallback: [...families.skip(1), memeRobotoFamily],
    fontWeight: weight,
    height: 1.05,
    letterSpacing: 0,
  );
}

/// Inner padding of a text box as a share of the shorter picture side.
const memeBoxPadding = 0.012;

/// The largest font size (logical pixels) at which [text] fits [size] with
/// line breaks; never below [minSize], so a long text gets small but is
/// never cut off.
double fitMemeFontSize(
  String text,
  Size size, {
  required TextStyle style,
  double minSize = 4,
}) {
  if (text.trim().isEmpty || size.width <= 0 || size.height <= 0) {
    return minSize;
  }
  // Moving a box keeps its size: the same fit is asked for every frame.
  final key =
      '${size.width.round()}x${size.height.round()}|$minSize|'
      '${style.fontFamily}|${style.fontWeight}|${style.height}|$text';
  if (_fitCache.remove(key) case final cached?) {
    return _fitCache[key] = cached;
  }
  final fitted = _fitMemeFontSize(text, size, style: style, minSize: minSize);
  _fitCache[key] = fitted;
  if (_fitCache.length > 400) _fitCache.remove(_fitCache.keys.first);
  return fitted;
}

/// Recently fitted font sizes, least recently used first.
final _fitCache = <String, double>{};

double _fitMemeFontSize(
  String text,
  Size size, {
  required TextStyle style,
  required double minSize,
}) {
  bool fits(double fontSize) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: style.copyWith(fontSize: fontSize),
      ),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
    )..layout(maxWidth: size.width);
    // A word longer than the line would overflow sideways.
    final widest = painter.computeLineMetrics().fold<double>(
      0,
      (max, line) => line.width > max ? line.width : max,
    );
    final ok = painter.height <= size.height && widest <= size.width + 0.5;
    painter.dispose();
    return ok;
  }

  var low = minSize;
  var high = size.height;
  if (!fits(low)) return minSize;
  for (var i = 0; i < 14; i++) {
    final mid = (low + high) / 2;
    if (fits(mid)) {
      low = mid;
    } else {
      high = mid;
    }
  }
  return low;
}

/// Where the picture of a meme stands while it is not on screen yet.
enum MemePictureStatus {
  /// The bytes are at hand (or this device simply does not hold them).
  settled,

  /// The picture is being loaded from the server.
  loading,

  /// Loading from the server failed; `retry` asks again.
  failed,
}

/// The picture bytes of [imageId] from this device's meme library (or from
/// [template] when it carries them). In a party with server sets
/// ([MemeServerPictures]) a picture this device does not hold is loaded by
/// its id from the server: [builder] is then called with
/// [MemePictureStatus.loading] first and never blocks.
class MemePictureBytes extends StatelessWidget {
  /// Resolves the bytes of [imageId].
  const MemePictureBytes({
    required this.imageId,
    required this.builder,
    this.template,
    super.key,
  });

  final String imageId;

  /// The template with bytes when at hand, or what the game knows about it
  /// (type, poster) without bytes.
  final MemeImage? template;

  /// Builds with the template and its bytes; `image` is `null` (or without
  /// bytes) while [MemePictureStatus] is not settled and when the picture
  /// is missing. `retry` is set after a failure.
  final Widget Function(
    BuildContext context,
    MemeImage? image,
    MemePictureStatus status,
    VoidCallback? retry,
  )
  builder;

  @override
  Widget build(BuildContext context) {
    if (template case final image? when image.asset.hasData) {
      return builder(context, image, MemePictureStatus.settled, null);
    }
    final access = MemeLibraryAccess.instance;
    final server = MemeServerPictures.accessOf(context);
    final remote =
        MemeServerPictures.enabledIn(context) && server.store != null;
    return FutureBuilder<void>(
      future: access.partyReady,
      builder: (context, snapshot) => ValueListenableBuilder<MemeLibrary?>(
        valueListenable: access.party,
        builder: (context, library, _) {
          final local = library?.images[imageId];
          if (local != null && !local.asset.hasData) {
            // Known to a browser, but not in its memory (#216).
            if (access.pictures case final pictures?) {
              return _ServerPicture(
                access: pictures,
                imageId: imageId,
                template: local,
                builder: builder,
              );
            }
          }
          // This device's own copy first; the server only once the library
          // is read and does not have the picture.
          if (!remote || library == null || (local?.asset.hasData ?? false)) {
            return builder(context, local, MemePictureStatus.settled, null);
          }
          return _ServerPicture(
            access: server,
            imageId: imageId,
            template: template,
            builder: builder,
          );
        },
      ),
    );
  }
}

/// Loads one picture by id from the server's meme store: the same picture
/// is requested once however many views show it, a failure is tried again
/// a few times on its own (a TV has nobody to tap) and can be retried by
/// hand.
class _ServerPicture extends StatefulWidget {
  const _ServerPicture({
    required this.access,
    required this.imageId,
    required this.template,
    required this.builder,
  });

  /// Where the picture comes from.
  final MemeServerAccess access;
  final String imageId;
  final MemeImage? template;
  final Widget Function(
    BuildContext context,
    MemeImage? image,
    MemePictureStatus status,
    VoidCallback? retry,
  )
  builder;

  @override
  State<_ServerPicture> createState() => _ServerPictureState();
}

class _ServerPictureState extends State<_ServerPicture> {
  /// Pauses before the automatic retries.
  static const _retryAfter = [
    Duration(seconds: 2),
    Duration(seconds: 6),
    Duration(seconds: 15),
  ];

  MemeImage? image;
  bool failed = false;
  int _attempt = 0;
  int _retries = 0;
  Timer? _retry;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(_ServerPicture oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageId != widget.imageId ||
        !identical(oldWidget.access, widget.access)) {
      _retries = 0;
      _start();
    }
  }

  @override
  void dispose() {
    _retry?.cancel();
    super.dispose();
  }

  /// Takes the picture from memory, or asks the server.
  void _start() {
    _retry?.cancel();
    final attempt = ++_attempt;
    final access = widget.access;
    final id = widget.imageId;
    image = access.cachedPicture(id, template: widget.template);
    failed = false;
    // Streamed pictures (#211): was it there in time?
    final stats = switch (access.store) {
      final LanMemeStore lan => lan.stats,
      _ => null,
    };
    if (image != null) {
      if (_retries == 0) stats?.shown(Duration.zero);
      return;
    }
    final watch = Stopwatch()..start();
    unawaited(
      access
          .loadPicture(id, template: widget.template)
          .then(
            (loaded) {
              stats?.shown(
                watch.elapsed == Duration.zero
                    ? const Duration(milliseconds: 1)
                    : watch.elapsed,
              );
              if (!mounted || attempt != _attempt) return;
              setState(() => image = loaded);
            },
            onError: (Object _) {
              if (!mounted || attempt != _attempt) return;
              setState(() => failed = true);
              if (_retries < _retryAfter.length) {
                _retry = Timer(_retryAfter[_retries++], () {
                  if (mounted) setState(_start);
                });
              }
            },
          ),
    );
  }

  void _retryNow() {
    _retries = 0;
    setState(_start);
  }

  @override
  Widget build(BuildContext context) => widget.builder(
    context,
    image,
    image != null
        ? MemePictureStatus.settled
        : failed
        ? MemePictureStatus.failed
        : MemePictureStatus.loading,
    failed ? _retryNow : null,
  );
}

/// A meme: [imageId] with [texts] in [boxes] (the template's boxes as the
/// host sent them) and the player's [extras].
class MemeView extends StatelessWidget {
  /// Draws a meme.
  const MemeView({
    required this.imageId,
    required this.boxes,
    this.texts = const [],
    this.extras = const [],
    this.removedBoxes = const {},
    this.crop,
    this.template,
    this.showHints = false,
    this.overlay,
    this.semanticLabel,
    super.key,
  });

  /// Shows [entry] on the template [template] (its boxes, or [boxes] when
  /// given, e.g. the boxes a result was rated with).
  factory MemeView.entry(
    MemeEntry entry,
    MemeImage? template, {
    List<MemeTextBox>? boxes,
    Key? key,
  }) {
    final layout = memeEntryLayout(entry, template, boxes: boxes ?? const []);
    return MemeView(
      key: key,
      imageId: entry.imageId,
      boxes: layout.boxes,
      crop: layout.crop,
      texts: entry.texts,
      extras: entry.extras,
      removedBoxes: entry.removedBoxes,
      template: template,
    );
  }

  final String imageId;
  final List<MemeTextBox> boxes;
  final List<String> texts;
  final List<MemeExtraText> extras;

  /// The part of the picture to show (#214), `null` for all of it. The
  /// [boxes] and [extras] stand on that part.
  final MemeCrop? crop;

  /// Boxes of the template the player removed (#140); never drawn.
  final Set<int> removedBoxes;

  /// Template with bytes when at hand (editor), or what the game knows
  /// about it without bytes (type and poster of a picture that is loaded
  /// from the server).
  final MemeImage? template;

  /// Shows the hints of empty boxes (the player's editor).
  final bool showHints;

  /// Drawn above the meme in picture coordinates (editors).
  final Widget Function(BuildContext context, Size size)? overlay;

  /// Read by screen readers; defaults to all texts.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => FutureBuilder<void>(
    future: ensureMemeFonts(),
    builder: (context, _) => _meme(context),
  );

  Widget _meme(BuildContext context) => MemePictureBytes(
    imageId: imageId,
    template: template,
    builder: (context, image, status, retry) {
      if (image == null || !image.asset.hasData) {
        final theme = Theme.of(context);
        final scheme = theme.colorScheme;
        // Three states, each with its own icon and words. Loading stands
        // still (no spinner): nothing animates without end, and the
        // picture replaces it as soon as it is there.
        final (key, icon, text) = switch (status) {
          MemePictureStatus.settled => (
            'meme-missing-template',
            Icons.image_not_supported_outlined,
            'Diese Vorlage fehlt auf diesem Gerät.',
          ),
          MemePictureStatus.loading => (
            'meme-loading-template',
            Icons.cloud_download_outlined,
            'Bild wird geladen …',
          ),
          MemePictureStatus.failed => (
            'meme-failed-template',
            Icons.cloud_off_outlined,
            'Bild konnte nicht geladen werden.',
          ),
        };
        return AspectRatio(
          aspectRatio: 4 / 3,
          child: Container(
            key: ValueKey(key),
            color: scheme.surfaceContainerHighest,
            padding: const EdgeInsets.all(QuizmoSpace.lg),
            // Scales with the picture it stands for: readable on the TV,
            // never cut off in a small tile.
            child: FractionallySizedBox(
              widthFactor: 0.85,
              child: FittedBox(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 200),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ExcludeSemantics(
                        child: Icon(
                          icon,
                          size: 32,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: QuizmoSpace.sm),
                      Text(
                        context.tr(text),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      if (retry != null)
                        TextButton.icon(
                          key: const ValueKey('meme-retry-template'),
                          onPressed: retry,
                          icon: const Icon(Icons.refresh),
                          label: Text(context.tr('Erneut versuchen')),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      }
      final ratio = image.shownRatio(crop) ?? 4 / 3;
      // While captioning ([showHints]) empty boxes show their hint; a
      // finished meme leaves boxes without text out (#140).
      final all = showHints
          ? [
              for (final (index, box) in boxes.indexed)
                if (!removedBoxes.contains(index))
                  (
                    box,
                    index < texts.length && texts[index].trim().isNotEmpty
                        ? texts[index]
                        : box.defaultText,
                    index < texts.length ? texts[index] : '',
                  ),
              for (final extra in extras) (extra.box, extra.text, extra.text),
            ]
          : [
              for (final (box, text) in memeShownTexts(
                boxes,
                texts,
                extras,
                removed: removedBoxes,
              ))
                (box, text, text),
            ];
      return Semantics(
        label:
            semanticLabel ??
            [
              if (image.name.isNotEmpty) image.name,
              for (final (_, text, _) in all)
                if (text.trim().isNotEmpty) text,
            ].join(' · '),
        image: true,
        child: AspectRatio(
          aspectRatio: ratio,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final size = constraints.biggest;
              return Stack(
                fit: StackFit.expand,
                children: [
                  MemeCropped(
                    crop: crop,
                    child: NearScreen(
                      builder: (context) => image.isVideo
                          ? _VideoPicture(image: image)
                          : _Picture(asset: image.asset),
                    ),
                  ),
                  for (final (box, text, typed) in all)
                    _BoxText(
                      box: box,
                      text: text,
                      size: size,
                      hint: showHints && typed.trim().isEmpty
                          ? (box.hint.isEmpty ? null : box.hint)
                          : null,
                    ),
                  if (overlay case final build?) build(context, size),
                ],
              );
            },
          ),
        ),
      );
    },
  );
}

/// Shows only the part [crop] of [child], which fills the whole picture. The
/// tree stays the same with and without a crop, so a video keeps running.
class MemeCropped extends StatelessWidget {
  /// Cuts [child]; `null` shows all of it.
  const MemeCropped({required this.crop, required this.child, super.key});

  final MemeCrop? crop;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final crop = this.crop ?? MemeCrop.full;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth / crop.width;
        final height = constraints.maxHeight / crop.height;
        return ClipRect(
          child: Stack(
            children: [
              Positioned(
                left: -crop.left * width,
                top: -crop.top * height,
                width: width,
                height: height,
                child: child,
              ),
            ],
          ),
        );
      },
    );
  }
}

/// The edge of a meme on a page: rounded corners and a hairline, so the
/// picture stands apart from any background (a dark template on the dark
/// stage, a light one on paper). It takes the size of [child].
class MemeFrame extends StatelessWidget {
  /// Frames [child], usually a [MemeView].
  const MemeFrame({
    required this.child,
    this.radius = QuizmoRadius.md,
    this.seed = 0,
    this.scale = 1,
    this.highlight = false,
    super.key,
  });

  /// The meme.
  final Widget child;

  /// Corner radius of the frame outside of a Meme-Party look.
  final double radius;

  /// Keeps what differs from frame to frame in a style (a tilt, a file
  /// name) the same on every rebuild: the place in a list, the round.
  final int seed;

  /// Size factor of the frame: 1 on a phone, about 2 on the TV.
  final double scale;

  /// Marks the meme that matters right now (the winner, the own one).
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    // In a party the style frames the meme (a taped print, a chat bubble,
    // a window).
    if (MemeLook.active(context)) {
      return memeSkinOf(
        context,
      ).frame(context, child, seed: seed, highlight: highlight, scale: scale);
    }
    final shape = BorderRadius.circular(radius);
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: shape,
        border: Border.all(
          color: Theme.of(context).colorScheme.outlineVariant,
          width: 1.5,
        ),
      ),
      child: ClipRRect(borderRadius: shape, child: child),
    );
  }
}

class _Picture extends StatefulWidget {
  const _Picture({required this.asset});

  /// The picture, with its bytes at hand.
  final MediaAsset asset;
  @override
  State<_Picture> createState() => _PictureState();
}

class _PictureState extends State<_Picture> {
  late MemoryImage image = MemoryImage(widget.asset.bytes!);

  /// From this size on a moving picture is not kept after it was shown.
  static const _heavy = 1024 * 1024;

  @override
  void didUpdateWidget(_Picture oldWidget) {
    super.didUpdateWidget(oldWidget);
    final bytes = widget.asset.bytes!;
    if (!identical(image.bytes, bytes)) {
      _letGo(oldWidget.asset);
      image = MemoryImage(bytes);
    }
  }

  @override
  void dispose() {
    _letGo(widget.asset);
    super.dispose();
  }

  /// Flutter's image cache counts one frame of a GIF but keeps the whole
  /// file with it, in browsers even a second time for the decoder: a few
  /// large ones filled the memory of a phone (#216). Another view that still
  /// shows the picture keeps it.
  void _letGo(MediaAsset asset) {
    final moves =
        asset.mimeType == 'image/gif' || asset.mimeType == 'image/webp';
    if (moves && image.bytes.length >= _heavy) {
      PaintingBinding.instance.imageCache.evict(image, includeLive: false);
    }
  }

  // An animated template (GIF, animated WebP) paints a new frame many times
  // a second. Its own layer keeps that from repainting the outlined texts
  // above it and the frame, page or TV stage around it with every frame.
  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: Image(
      image: image,
      fit: BoxFit.fill,
      gaplessPlayback: true,
      excludeFromSemantics: true,
    ),
  );
}

/// A video template: the MP4 plays silently in a loop on every device (it
/// is part of the picture, not media the host starts). Until it runs, and
/// when the device cannot play it, the poster stands in.
class _VideoPicture extends StatefulWidget {
  const _VideoPicture({required this.image});
  final MemeImage image;
  @override
  State<_VideoPicture> createState() => _VideoPictureState();
}

class _VideoPictureState extends State<_VideoPicture> {
  VideoPlayerController? controller;
  MediaPlaybackSource? source;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(_VideoPicture oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image.id != widget.image.id) {
      _release();
      failed = false;
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final id = widget.image.id;
    try {
      final prepared = await MediaPlaybackSource.prepare(
        Uri.dataFromBytes(widget.image.asset.bytes!, mimeType: 'video/mp4'),
      );
      if (!mounted || widget.image.id != id) {
        await prepared.dispose();
        return;
      }
      source = prepared;
      final video = createMediaVideoController(prepared.uri);
      controller = video;
      await video.initialize().timeout(const Duration(seconds: 30));
      await video.setVolume(0);
      await video.setLooping(true);
      await video.play();
      if (mounted) setState(() {});
    } on Object {
      if (mounted && widget.image.id == id) setState(() => failed = true);
    }
  }

  void _release() {
    final video = controller;
    final prepared = source;
    controller = null;
    source = null;
    if (video != null) {
      unawaited(video.dispose().whenComplete(() async => prepared?.dispose()));
    } else {
      unawaited(prepared?.dispose());
    }
  }

  @override
  void dispose() {
    _release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final video = controller;
    final running = video != null && video.value.isInitialized && !failed;
    return Stack(
      fit: StackFit.expand,
      children: [
        MemeStill(image: widget.image, showVideoBadge: false, whole: true),
        if (running)
          FittedBox(
            fit: BoxFit.fill,
            child: SizedBox(
              width: video.value.size.width,
              height: video.value.size.height,
              child: VideoPlayer(video),
            ),
          ),
        if (failed && widget.image.poster == null)
          Center(
            child: Padding(
              padding: const EdgeInsets.all(QuizmoSpace.md),
              child: Text(
                context.tr(
                  'Video kann auf diesem Gerät nicht abgespielt werden.',
                ),
                textAlign: TextAlign.center,
              ),
            ),
          ),
      ],
    );
  }
}

/// A still of [image] for lists and grids: the picture (a GIF shows its
/// first frame, marked "GIF", and plays while it is held down), or the poster of a video template with a small video mark;
/// a video without poster shows a placeholder. Nothing moves and every
/// picture is decoded only as large as it is drawn ([MemeStillImage]), so
/// sets of thousands of templates stay light on a phone.
class MemeStill extends StatefulWidget {
  /// Draws the still.
  const MemeStill({
    required this.image,
    this.fit = BoxFit.fill,
    this.cacheHeight,
    this.showVideoBadge = true,
    this.whole = false,
    super.key,
  });

  final MemeImage image;
  final BoxFit fit;

  /// Shows all of the picture although the template is cropped (#214).
  final bool whole;

  /// Decoding height in pixels (thumbnails), or `null` for full size.
  final int? cacheHeight;

  /// Marks video and GIF templates (lists); off under a running video.
  final bool showVideoBadge;

  @override
  State<MemeStill> createState() => _MemeStillState();
}

class _MemeStillState extends State<MemeStill> {
  /// A GIF plays while it is held down (and only then).
  bool playing = false;

  MemeImage get image => widget.image;

  bool get _isGif => image.asset.mimeType == 'image/gif';

  @override
  Widget build(BuildContext context) {
    final crop = image.crop;
    if (crop == null || widget.whole) return _still(context, widget.fit);
    final cropped = MemeCropped(
      crop: crop,
      child: _still(context, BoxFit.fill),
    );
    return widget.fit == BoxFit.fill
        ? cropped
        : Center(
            child: AspectRatio(
              aspectRatio: image.shownRatio(crop) ?? 4 / 3,
              child: cropped,
            ),
          );
  }

  Widget _still(BuildContext context, BoxFit fit) {
    final scheme = Theme.of(context).colorScheme;
    final bytes = image.stillBytes;
    final picture = bytes == null
        ? ColoredBox(
            key: const ValueKey('meme-video-placeholder'),
            color: scheme.surfaceContainerHighest,
            child: Center(
              child: Icon(Icons.movie_outlined, color: scheme.onSurfaceVariant),
            ),
          )
        : LayoutBuilder(
            builder: (context, constraints) {
              final ratio = MediaQuery.devicePixelRatioOf(context);
              int? pixels(double extent) => extent.isFinite && extent > 0
                  ? (extent * ratio).ceil()
                  : null;
              final width = pixels(constraints.maxWidth);
              final height =
                  widget.cacheHeight ?? pixels(constraints.maxHeight);
              return Image(
                key: ValueKey(playing ? 'meme-gif-playing' : 'meme-still'),
                image: playing
                    // Every frame, but still only at the drawn size.
                    ? ResizeImage.resizeIfNeeded(
                        width,
                        null,
                        MemoryImage(bytes),
                      )
                    : MemeStillImage(
                        bytes,
                        id:
                            (image.isVideo ? image.poster?.id : null) ??
                            image.id,
                        width: width,
                        height: height,
                      ),
                fit: fit,
                gaplessPlayback: true,
                semanticLabel: image.name.isEmpty ? null : image.name,
              );
            },
          );
    final badge = !widget.showVideoBadge
        ? null
        : image.isVideo
        ? _StillBadge(
            child: Icon(
              Icons.play_arrow_rounded,
              size: 14,
              color: scheme.onSurface,
              semanticLabel: context.tr('Video'),
            ),
          )
        : _isGif
        ? _StillBadge(
            key: const ValueKey('meme-gif-badge'),
            child: Text(
              'GIF',
              semanticsLabel: context.tr('Animiertes GIF'),
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: scheme.onSurface,
                fontWeight: FontWeight.w800,
                height: 1,
              ),
            ),
          )
        : null;
    if (badge == null) return picture;
    final stack = Stack(
      fit: StackFit.expand,
      children: [
        picture,
        Align(alignment: Alignment.bottomRight, child: badge),
      ],
    );
    if (!_isGif || bytes == null) return stack;
    // Held down, the GIF plays; a short tap stays with the tile (editing).
    return GestureDetector(
      key: ValueKey('meme-gif-hold-${image.id}'),
      onLongPressStart: (_) => setState(() => playing = true),
      onLongPressEnd: (_) => setState(() => playing = false),
      onLongPressCancel: () => setState(() => playing = false),
      child: stack,
    );
  }
}

/// The small mark in the corner of a still (video, GIF): readable on any
/// picture.
class _StillBadge extends StatelessWidget {
  const _StillBadge({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(2),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.8),
        borderRadius: BorderRadius.circular(QuizmoRadius.sm),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: child,
      ),
    ),
  );
}

class _BoxText extends StatefulWidget {
  const _BoxText({
    required this.box,
    required this.text,
    required this.size,
    this.hint,
  });

  final MemeTextBox box;
  final String text;
  final Size size;
  final String? hint;

  @override
  State<_BoxText> createState() => _BoxTextState();
}

class _BoxTextState extends State<_BoxText> {
  @override
  void initState() {
    super.initState();
    PaintingBinding.instance.systemFonts.addListener(_fontsChanged);
  }

  @override
  void dispose() {
    PaintingBinding.instance.systemFonts.removeListener(_fontsChanged);
    super.dispose();
  }

  /// A browser loads fonts for emoji and foreign scripts when they are
  /// needed first. The size fitted before then no longer fits: the last
  /// characters would wrap into a line nobody sees.
  void _fontsChanged() {
    _fitCache.clear();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final _BoxText(:box, :text, :size, :hint) = widget;
    final padding = memeBoxPadding * size.shortestSide;
    final rect = Rect.fromLTRB(
      box.left * size.width,
      box.top * size.height,
      box.right * size.width,
      box.bottom * size.height,
    );
    final inner = Size(
      (rect.width - 2 * padding).clamp(1, double.infinity),
      (rect.height - 2 * padding).clamp(1, double.infinity),
    );
    final shown = hint ?? text;
    final base = memeTextStyle(box.font);
    final fontSize = fitMemeFontSize(shown, inner, style: base);
    final style = base.copyWith(fontSize: fontSize);
    final align = switch (box.align) {
      MemeTextAlign.left => TextAlign.left,
      MemeTextAlign.center => TextAlign.center,
      MemeTextAlign.right => TextAlign.right,
    };
    final fill = switch (box.style) {
      MemeTextStyle.outline || MemeTextStyle.plainLight => Colors.white,
      MemeTextStyle.plainDark => Colors.black,
    };
    final dark = box.whiteBackground ? Colors.black : fill;
    Widget label = Text(
      shown,
      textAlign: align,
      style: style.copyWith(
        color: hint != null ? dark.withValues(alpha: 0.45) : dark,
      ),
    );
    if (box.style == MemeTextStyle.outline && !box.whiteBackground) {
      label = Stack(
        children: [
          Text(
            shown,
            textAlign: align,
            style: style.copyWith(
              foreground: Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = (fontSize / 14).clamp(1, 5)
                ..strokeJoin = StrokeJoin.round
                ..color = Colors.black.withValues(
                  alpha: hint != null ? 0.45 : 1,
                ),
            ),
          ),
          label,
        ],
      );
    }
    return Positioned.fromRect(
      rect: rect,
      child: Transform.rotate(
        angle: box.rotation * 3.141592653589793 / 180,
        child: Container(
          color: box.whiteBackground ? Colors.white : null,
          padding: EdgeInsets.all(padding),
          alignment: switch (box.align) {
            MemeTextAlign.left => Alignment.centerLeft,
            MemeTextAlign.center => Alignment.center,
            MemeTextAlign.right => Alignment.centerRight,
          },
          child: ExcludeSemantics(child: label),
        ),
      ),
    );
  }
}

/// Chips to choose the font of a text box, each label in its own font.
class MemeFontChips extends StatelessWidget {
  /// Creates the chips.
  const MemeFontChips({
    required this.selected,
    required this.onSelected,
    super.key,
  });

  final MemeFont selected;
  final ValueChanged<MemeFont> onSelected;

  @override
  Widget build(BuildContext context) => FutureBuilder<void>(
    future: ensureMemeFonts(),
    builder: (context, _) => Wrap(
      spacing: QuizmoSpace.sm,
      runSpacing: QuizmoSpace.xs,
      children: [
        for (final (font, label) in [
          (MemeFont.roboto, 'Roboto (überall gleich)'),
          (MemeFont.impact, 'Impact'),
          (MemeFont.arial, 'Arial'),
          (MemeFont.serif, 'Serif'),
        ])
          ChoiceChip(
            key: ValueKey('meme-font-${font.name}'),
            selected: font == selected,
            onSelected: (_) => onSelected(font),
            label: Text(
              context.tr(label),
              style: memeTextStyle(font).copyWith(height: 1.2),
            ),
          ),
      ],
    ),
  );
}

/// The first frame of a picture, decoded no larger than [width] × [height]
/// device pixels (whichever is given; enough to cover the box). Lists of
/// meme templates draw these: a GIF does not play there, and a picture of
/// several megapixels takes a thumbnail's memory instead of its full size.
@immutable
class MemeStillImage extends ImageProvider<MemeStillImage> {
  /// A still of [bytes]; [id] (the asset id) identifies it in the cache.
  const MemeStillImage(this.bytes, {required this.id, this.width, this.height});

  final Uint8List bytes;
  final String id;
  final int? width;
  final int? height;

  @override
  Future<MemeStillImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<MemeStillImage>(this);

  @override
  ImageStreamCompleter loadImage(
    MemeStillImage key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(_load(decode));

  Future<ImageInfo> _load(ImageDecoderCallback decode) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final codec = await decode(buffer, getTargetSize: _targetSize);
    try {
      final frame = await codec.getNextFrame();
      return ImageInfo(image: frame.image, debugLabel: id);
    } finally {
      codec.dispose();
    }
  }

  /// Scales down (never up) so the picture still covers the box.
  ui.TargetImageSize _targetSize(int intrinsicWidth, int intrinsicHeight) {
    final scales = [
      if (width case final width?) width / intrinsicWidth,
      if (height case final height?) height / intrinsicHeight,
    ];
    if (scales.isEmpty) return const ui.TargetImageSize();
    final scale = scales.reduce((a, b) => a > b ? a : b);
    if (scale >= 1) return const ui.TargetImageSize();
    return ui.TargetImageSize(
      width: (intrinsicWidth * scale).ceil().clamp(1, intrinsicWidth),
      height: (intrinsicHeight * scale).ceil().clamp(1, intrinsicHeight),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is MemeStillImage &&
      other.id == id &&
      other.width == width &&
      other.height == height;

  @override
  int get hashCode => Object.hash(id, width, height);
}
