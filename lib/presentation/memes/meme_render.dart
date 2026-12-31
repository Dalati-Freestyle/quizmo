/// Memes as plain pictures (#116): the template and its texts drawn into
/// one PNG, laid out like [MemeView] does on screen, to save a single meme
/// or export every meme of the party as a ZIP.
library;

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/data/background.dart';
import '../../core/data/export_names.dart';
import '../../core/data/meme_gif.dart';
import '../../core/data/mp4.dart';
import '../../core/models/models.dart';
import '../l10n/app_localizations.dart';
import 'meme_file_transfer.dart';
import 'meme_library_access.dart';
import 'meme_server_access.dart';
import 'meme_video_encoder.dart';
import 'meme_video_frames.dart';
import 'meme_view.dart';

/// Longest side of a rendered meme in pixels; larger templates are scaled
/// down, smaller ones keep their size.
const memeRenderMaxSide = 2048;

/// The part [crop] of [template] (with bytes; `null`: all of it) with [texts]
/// in [boxes] and the [extras] as one PNG. A GIF gives its first frame, a video its poster (or a grey area
/// without one).
Future<Uint8List> renderMemePng({
  required MemeImage template,
  required List<MemeTextBox> boxes,
  List<String> texts = const [],
  List<MemeExtraText> extras = const [],
  Set<int> removedBoxes = const {},
  MemeCrop? crop,
  int maxSide = memeRenderMaxSide,
}) async {
  await ensureMemeFonts();
  ui.Image? picture;
  if (template.stillBytes case final bytes?) {
    final codec = await ui.instantiateImageCodec(bytes);
    picture = (await codec.getNextFrame()).image;
    codec.dispose();
  }
  final ratio = template.shownRatio(crop) ?? 4 / 3;
  final part = crop ?? MemeCrop.full;
  final (sourceWidth, sourceHeight) = picture == null
      ? (1280.0, 1280 / ratio)
      : (picture.width * part.width, picture.height * part.height);
  final scale = math.min(1.0, maxSide / math.max(sourceWidth, sourceHeight));
  final size = Size(
    math.max(1, (sourceWidth * scale).roundToDouble()),
    math.max(1, (sourceHeight * scale).roundToDouble()),
  );
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder, Offset.zero & size);
  if (picture != null) {
    canvas.drawImageRect(
      picture,
      Rect.fromLTWH(
        part.left * picture.width,
        part.top * picture.height,
        sourceWidth,
        sourceHeight,
      ),
      Offset.zero & size,
      Paint()..filterQuality = FilterQuality.high,
    );
    picture.dispose();
  } else {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.grey);
  }
  for (final (box, text) in memeShownTexts(
    boxes,
    texts,
    extras,
    removed: removedBoxes,
  )) {
    _paintBox(canvas, size, box, text);
  }
  final image = await recorder.endRecording().toImage(
    size.width.toInt(),
    size.height.toInt(),
  );
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

/// Only the texts of a meme, on a transparent [width] × [height] picture
/// (PNG): the layer an animated export draws on every frame (#147).
Future<Uint8List> renderMemeOverlayPng({
  required int width,
  required int height,
  required List<MemeTextBox> boxes,
  List<String> texts = const [],
  List<MemeExtraText> extras = const [],
  Set<int> removedBoxes = const {},
}) async {
  final image = await _textLayer(
    width: width,
    height: height,
    boxes: boxes,
    texts: texts,
    extras: extras,
    removedBoxes: removedBoxes,
  );
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

Future<ui.Image> _textLayer({
  required int width,
  required int height,
  required List<MemeTextBox> boxes,
  required List<String> texts,
  required List<MemeExtraText> extras,
  required Set<int> removedBoxes,
}) async {
  await ensureMemeFonts();
  final size = Size(width.toDouble(), height.toDouble());
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder, Offset.zero & size);
  for (final (box, text) in memeShownTexts(
    boxes,
    texts,
    extras,
    removed: removedBoxes,
  )) {
    _paintBox(canvas, size, box, text);
  }
  return recorder.endRecording().toImage(width, height);
}

/// The file format of a moving meme.
enum MemeMotion {
  /// H.264 video without sound: small and in the template's own size. The
  /// default wherever the person does not choose.
  mp4,

  /// Animated GIF: much larger, smaller picture, fewer frames.
  gif,
}

/// Whether a meme of [template] moves, as far as that is known without
/// decoding it: videos, GIFs and WebP files that say so in their header.
bool memeMoves(MemeImage template) {
  if (template.isVideo || template.asset.mimeType == 'image/gif') return true;
  if (template.asset.mimeType != 'image/webp') return false;
  final bytes = template.asset.bytes;
  // "VP8X" and its animation flag.
  return bytes != null &&
      bytes.length > 20 &&
      bytes[12] == 0x56 &&
      bytes[15] == 0x58 &&
      bytes[20] & 2 != 0;
}

/// A meme ready to be saved: its bytes, file ending and type. [frozen] when
/// the template moves but only a still picture could be made of it (#217),
/// [noVideo] when a video was wanted but only a GIF could be made.
typedef MemeFile = ({
  Uint8List bytes,
  String extension,
  String mimeType,
  bool frozen,
  bool noVideo,
});

// Top level jobs for the background: they take nothing along but their
// arguments (#159).
Uint8List? _gifOfTemplate(
  ({Uint8List gif, Uint8List overlay, MemeCrop? crop}) job,
) => composeMemeGif(job.gif, job.overlay, crop: job.crop);

Uint8List? _gifOfFrames(
  ({
    List<Uint8List> frames,
    int width,
    int height,
    int frameDurationMs,
    List<int>? durationsMs,
    Uint8List overlay,
    MemeCrop? crop,
  })
  job,
) => composeMemeGifFromFrames(
  job.frames,
  width: job.width,
  height: job.height,
  frameDurationMs: job.frameDurationMs,
  durationsMs: job.durationsMs,
  overlayPng: job.overlay,
  crop: job.crop,
);

/// The meme as a file: a template that moves gives a file that moves, as
/// [motion] says, with the texts on every frame; everything else is a PNG.
///
/// A video needs an encoder on the device ([memeVideoEncoder]); without one
/// the meme becomes a GIF and is marked as `noVideo`. Where the device cannot
/// even read the frames ([canReadVideoFrames]) it is a still picture, marked
/// as `frozen` (#217). Whoever saves or shares the file says both.
Future<MemeFile> renderMemeFile({
  required MemeImage template,
  required List<MemeTextBox> boxes,
  List<String> texts = const [],
  List<MemeExtraText> extras = const [],
  Set<int> removedBoxes = const {},
  MemeCrop? crop,
  MemeMotion motion = MemeMotion.mp4,
}) async {
  if (motion == MemeMotion.mp4 && memeVideoEncoder.available) {
    try {
      final mp4 = await _renderMp4(
        template,
        crop ?? MemeCrop.full,
        (width, height) => _textLayer(
          width: width,
          height: height,
          boxes: boxes,
          texts: texts,
          extras: extras,
          removedBoxes: removedBoxes,
        ),
      );
      if (mp4 != null) {
        return (
          bytes: mp4,
          extension: 'mp4',
          mimeType: 'video/mp4',
          frozen: false,
          noVideo: false,
        );
      }
    } on Object catch (error) {
      // The GIF below still moves, marked as such.
      debugPrint('Meme video export failed: $error');
    }
  }
  MemeFile animation(Uint8List bytes) => (
    bytes: bytes,
    extension: 'gif',
    mimeType: 'image/gif',
    frozen: false,
    noVideo: motion == MemeMotion.mp4,
  );
  // What the meme shows of a frame of this size, scaled for a GIF. Frames
  // are read larger when only a part of them is shown.
  final part = crop ?? MemeCrop.full;
  ({int width, int height}) shown(int width, int height) => memeGifSize(
    math.max(1, (width * part.width).round()),
    math.max(1, (height * part.height).round()),
  );
  final frameSide = math.min(
    2 * memeGifMaxSide,
    (memeGifMaxSide / math.max(part.width, part.height)).ceil(),
  );
  Future<Uint8List> overlay(int width, int height) => renderMemeOverlayPng(
    width: width,
    height: height,
    boxes: boxes,
    texts: texts,
    extras: extras,
    removedBoxes: removedBoxes,
  );
  final bytes = template.asset.bytes;
  // A video always moves; a picture once it is known to have more frames.
  var moves = template.isVideo;
  try {
    if (template.asset.mimeType == 'image/gif' && bytes != null) {
      final codec = await ui.instantiateImageCodec(bytes);
      final frames = codec.frameCount;
      final first = (await codec.getNextFrame()).image;
      final size = shown(first.width, first.height);
      first.dispose();
      codec.dispose();
      if (frames > 1) {
        moves = true;
        final layer = await overlay(size.width, size.height);
        final gif = await computeInBackground(_gifOfTemplate, (
          gif: bytes,
          overlay: layer,
          crop: crop,
        ));
        if (gif != null) return animation(gif);
      }
    } else if (template.asset.mimeType == 'image/webp' && bytes != null) {
      final webp = await _webpFrames(bytes, maxSide: frameSide);
      if (webp != null) {
        moves = true;
        final size = shown(webp.width, webp.height);
        final layer = await overlay(size.width, size.height);
        final gif = await computeInBackground(_gifOfFrames, (
          frames: webp.frames,
          width: webp.width,
          height: webp.height,
          frameDurationMs: 100,
          durationsMs: webp.durationsMs,
          overlay: layer,
          crop: crop,
        ));
        if (gif != null) return animation(gif);
      }
    } else if (template.isVideo && bytes != null) {
      final video = await captureMemeVideoFrames(
        bytes,
        mimeType: template.asset.mimeType,
        maxSide: frameSide,
      );
      if (video != null && video.frames.length > 1) {
        final size = shown(video.width, video.height);
        final layer = await overlay(size.width, size.height);
        final gif = await computeInBackground(_gifOfFrames, (
          frames: video.frames,
          width: video.width,
          height: video.height,
          frameDurationMs: video.frameDurationMs,
          durationsMs: null,
          overlay: layer,
          crop: crop,
        ));
        if (gif != null) return animation(gif);
      }
    }
  } on Object catch (error) {
    // The still picture below is still a meme, marked as frozen.
    debugPrint('Animated meme export failed: $error');
  }
  return (
    bytes: await renderMemePng(
      template: template,
      boxes: boxes,
      texts: texts,
      extras: extras,
      removedBoxes: removedBoxes,
      crop: crop,
    ),
    extension: 'png',
    mimeType: 'image/png',
    frozen: moves,
    noVideo: false,
  );
}

/// [template] as a video that shows [crop], with the [texts] drawn for its
/// size; `null` when it does not move. One frame is held at a time.
Future<Uint8List?> _renderMp4(
  MemeImage template,
  MemeCrop crop,
  Future<ui.Image> Function(int width, int height) texts,
) async {
  final bytes = template.asset.bytes;
  if (bytes == null || !memeMoves(template)) return null;
  ({int width, int height}) shown(int width, int height) => memeVideoSize(
    math.max(1, (width * crop.width).round()),
    math.max(1, (height * crop.height).round()),
  );
  if (template.isVideo) {
    final source = readMp4Video(bytes);
    if (source == null) throw const FormatException('Not a readable MP4.');
    final size = shown(source.width, source.height);
    final layer = await texts(size.width, size.height);
    try {
      return await memeVideoEncoder.encodeVideo(bytes, (
        source: source,
        crop: crop,
        width: size.width,
        height: size.height,
        fps: source.frameTimes.isEmpty || source.duration <= 0
            ? 30
            : source.frameTimes.length * 1000000 / source.duration,
        texts: layer,
      ));
    } finally {
      layer.dispose();
    }
  }

  final codec = await ui.instantiateImageCodec(bytes);
  MemeVideoWriter? writer;
  ui.Image? layer;
  try {
    if (codec.frameCount < 2) return null;
    var time = Duration.zero;
    for (var i = 0; i < codec.frameCount; i++) {
      final frame = await codec.getNextFrame();
      final picture = frame.image;
      try {
        // Frames without a duration are shown like browsers do.
        final duration = frame.duration > Duration.zero
            ? frame.duration
            : const Duration(milliseconds: 100);
        final size = shown(picture.width, picture.height);
        layer ??= await texts(size.width, size.height);
        writer ??= await memeVideoEncoder.open(
          width: size.width,
          height: size.height,
          fps: 1000000 / duration.inMicroseconds,
        );
        final composed = await _compose(picture, crop, layer);
        try {
          await writer.add(composed, time, duration);
        } finally {
          composed.dispose();
        }
        time += duration;
      } finally {
        picture.dispose();
      }
      if (time >= memeVideoMaxDuration) break;
    }
    final finished = writer!;
    writer = null;
    return await finished.finish();
  } finally {
    await writer?.cancel();
    layer?.dispose();
    codec.dispose();
  }
}

/// The [crop] of [picture] below [layer], in the size of [layer]. Videos know
/// no transparency: what is see-through becomes white.
Future<ui.Image> _compose(ui.Image picture, MemeCrop crop, ui.Image layer) {
  final target = Offset.zero & Size(layer.width * 1.0, layer.height * 1.0);
  final recorder = ui.PictureRecorder();
  Canvas(recorder, target)
    ..drawRect(target, Paint()..color = Colors.white)
    ..drawImageRect(
      picture,
      Rect.fromLTRB(
        crop.left * picture.width,
        crop.top * picture.height,
        crop.right * picture.width,
        crop.bottom * picture.height,
      ),
      target,
      Paint()..filterQuality = FilterQuality.medium,
    )
    ..drawImage(layer, Offset.zero, Paint());
  return recorder.endRecording().toImage(layer.width, layer.height);
}

/// The frames of an animated WebP as the platform composes them, scaled for
/// an animated export; `null` for a still one.
Future<
  ({List<Uint8List> frames, List<int> durationsMs, int width, int height})?
>
_webpFrames(Uint8List bytes, {required int maxSide}) async {
  var codec = await ui.instantiateImageCodec(bytes);
  try {
    if (codec.frameCount < 2) return null;
    final first = (await codec.getNextFrame()).image;
    final size = memeGifSize(first.width, first.height, maxSide: maxSide);
    first.dispose();
    codec.dispose();
    codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: size.width,
      targetHeight: size.height,
    );
    // Sampled here already: every frame is an uncompressed picture.
    final step = (codec.frameCount / memeGifMaxFrames).ceil();
    final frames = <Uint8List>[];
    final durations = <int>[];
    for (var i = 0; i < codec.frameCount; i++) {
      final frame = await codec.getNextFrame();
      final ms = frame.duration.inMilliseconds;
      final shown = ms <= 0 ? 100 : ms;
      if (i % step == 0) {
        final data = await frame.image.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        );
        frames.add(data!.buffer.asUint8List());
        durations.add(shown);
      } else {
        durations.last += shown;
      }
      frame.image.dispose();
    }
    return (
      frames: frames,
      durationsMs: durations,
      width: size.width,
      height: size.height,
    );
  } finally {
    codec.dispose();
  }
}

/// Draws one box like `_BoxText` of [MemeView]: background, fitted text,
/// outline, rotation around the box centre.
void _paintBox(Canvas canvas, Size size, MemeTextBox box, String text) {
  final padding = memeBoxPadding * size.shortestSide;
  final rect = Rect.fromLTRB(
    box.left * size.width,
    box.top * size.height,
    box.right * size.width,
    box.bottom * size.height,
  );
  final inner = Size(
    math.max(1, rect.width - 2 * padding),
    math.max(1, rect.height - 2 * padding),
  );
  canvas
    ..save()
    ..translate(rect.center.dx, rect.center.dy)
    ..rotate(box.rotation * math.pi / 180)
    ..translate(-rect.center.dx, -rect.center.dy);
  if (box.whiteBackground) {
    canvas.drawRect(rect, Paint()..color = Colors.white);
  }
  if (text.trim().isNotEmpty) {
    final base = memeTextStyle(box.font);
    final fontSize = fitMemeFontSize(text, inner, style: base);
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
    TextPainter painter(TextStyle style) => TextPainter(
      text: TextSpan(text: text, style: style),
      textAlign: align,
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: inner.width);
    final filled = painter(
      style.copyWith(color: box.whiteBackground ? Colors.black : fill),
    );
    final left = switch (box.align) {
      MemeTextAlign.left => rect.left + padding,
      MemeTextAlign.center => rect.center.dx - filled.width / 2,
      MemeTextAlign.right => rect.right - padding - filled.width,
    };
    final offset = Offset(left, rect.center.dy - filled.height / 2);
    if (box.style == MemeTextStyle.outline && !box.whiteBackground) {
      final outline = painter(
        style.copyWith(
          foreground: Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = (fontSize / 14).clamp(1, 5)
            ..strokeJoin = StrokeJoin.round
            ..color = Colors.black,
        ),
      );
      outline.paint(canvas, offset);
      outline.dispose();
    }
    filled.paint(canvas, offset);
    filled.dispose();
  }
  canvas.restore();
}

/// The PNG of [result] from this device's meme library, or, in a party
/// with server sets, with the picture loaded by id from the server; `null`
/// when the template is missing here (or cannot be loaded).
Future<Uint8List?> renderMemeResult(MemeResult result, MemeState? meme) async {
  final template = await _resultTemplate(result, meme);
  if (template == null) return null;
  return renderMemePng(
    template: template,
    boxes: _resultLayout(result, meme, template).boxes,
    crop: _resultLayout(result, meme, template).crop,
    texts: result.entry.texts,
    extras: result.entry.extras,
    removedBoxes: result.entry.removedBoxes,
  );
}

/// [result] as a file, moving like its template ([renderMemeFile]).
Future<MemeFile?> renderMemeResultFile(
  MemeResult result,
  MemeState? meme, {
  MemeMotion motion = MemeMotion.mp4,
}) async {
  final template = await _resultTemplate(result, meme);
  if (template == null) return null;
  return renderMemeFile(
    template: template,
    motion: motion,
    boxes: _resultLayout(result, meme, template).boxes,
    crop: _resultLayout(result, meme, template).crop,
    texts: result.entry.texts,
    extras: result.entry.extras,
    removedBoxes: result.entry.removedBoxes,
  );
}

({MemeCrop? crop, List<MemeTextBox> boxes}) _resultLayout(
  MemeResult result,
  MemeState? meme,
  MemeImage template,
) => memeEntryLayout(
  result.entry,
  meme?.templates[result.entry.imageId] ?? template,
  boxes: result.boxes,
);

/// The template of [result] with its bytes, from the library or the server.
Future<MemeImage?> _resultTemplate(MemeResult result, MemeState? meme) async {
  final access = MemeLibraryAccess.instance;
  final library = await access.loadForParty();
  final id = result.entry.imageId;
  final own = library.images[id];
  final known = own ?? meme?.templates[id];
  var template = own;
  // This device's own picture (a browser reads it now, #216), pictures from
  // the LAN host while it streams (#211), else the server.
  final source = own != null && access.pictures != null
      ? access.pictures
      : (meme?.streamed ?? false)
      ? MemeServerAccess.lanParty
      : (meme?.usesServerSets ?? false) || MemeServerAccess.instance.plays(meme)
      ? MemeServerAccess.instance
      : null;
  if (!(template?.asset.hasData ?? false) && source != null) {
    try {
      template = await source.loadPicture(id, template: known);
    } on Object {
      template = null;
    }
  }
  if (template == null || !template.asset.hasData) return null;
  return template;
}

/// Whether the meme of [result] moves ([memeMoves]). The picture is only
/// loaded where its type does not say (WebP).
Future<bool> _resultMoves(MemeResult result, MemeState? meme) async {
  final id = result.entry.imageId;
  final library = await MemeLibraryAccess.instance.loadForParty();
  var template = library.images[id] ?? meme?.templates[id];
  if (template?.asset case final asset?
      when asset.mimeType == 'image/webp' && !asset.hasData) {
    template = await _resultTemplate(result, meme);
  }
  return template != null && memeMoves(template);
}

/// A file name part made of [text]: letters, digits and dashes only.
String memeFileStem(String text) {
  final cleaned = text
      .trim()
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  return cleaned.isEmpty ? 'meme' : cleaned;
}

/// The file name of the meme of [authorName] at [place] of [round].
String memeResultFileName(
  int round,
  int place,
  String authorName, {
  String extension = 'png',
}) =>
    'runde-${'$round'.padLeft(2, '0')}-platz-$place-'
    '${memeFileStem(authorName)}.$extension';

/// Every meme of [game]'s Meme-Party in one ZIP, round by round, moving ones
/// as [motion] says and the others as PNG (#147); memes whose template this
/// device lacks are left out (counted in `missing`), `frozen` counts moving
/// templates saved as a still and `noVideo` those that became a GIF instead
/// of a video.
Future<({Uint8List zip, int count, int missing, int frozen, int noVideo})>
memePartyZip(GameState game, {MemeMotion motion = MemeMotion.mp4}) async {
  final meme = game.meme;
  final archive = Archive();
  var count = 0;
  var missing = 0;
  var frozen = 0;
  var noVideo = 0;
  for (final (roundIndex, round) in (meme?.history ?? const []).indexed) {
    for (final (index, result) in round.indexed) {
      final file = await renderMemeResultFile(result, meme, motion: motion);
      if (file == null) {
        missing++;
        continue;
      }
      if (file.frozen) frozen++;
      if (file.noVideo) noVideo++;
      archive.addFile(
        ArchiveFile.bytes(
          memeResultFileName(
            roundIndex + 1,
            index + 1,
            game.players[result.authorId]?.name ?? result.authorId,
            extension: file.extension,
          ),
          file.bytes,
        ),
      );
      count++;
    }
  }
  return (
    zip: Uint8List.fromList(ZipEncoder().encode(archive)),
    count: count,
    missing: missing,
    frozen: frozen,
    noVideo: noVideo,
  );
}

void _tell(BuildContext context, String message) =>
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(message)));

/// What to say after saving [file]: a still of a moving template and a GIF
/// instead of a video say so.
String memeSavedText(MemeFile file) => file.frozen
    ? 'Als Standbild gespeichert. Die Animation ließ sich hier nicht erstellen.'
    : file.noVideo
    ? 'Als GIF gespeichert. Ein Video ließ sich hier nicht erstellen.'
    : 'Meme gespeichert.';

/// The note after sharing [file], `null` when there is nothing to explain.
String? memeSharedNote(MemeFile file) => file.frozen
    ? 'Als Standbild geteilt. Die Animation ließ sich hier nicht erstellen.'
    : file.noVideo
    ? 'Als GIF geteilt. Ein Video ließ sich hier nicht erstellen.'
    : null;

/// Asks for the format of a moving meme; `null` when the person cancels.
/// Where no video can be made nobody is asked: the meme becomes a GIF and
/// [memeSavedText] says so.
Future<MemeMotion?> askMemeMotion(BuildContext context) async {
  if (!memeVideoEncoder.available) return MemeMotion.mp4;
  return showDialog<MemeMotion>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(context.tr('Wie speichern?')),
      content: Text(context.tr(memeMotionHint)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.tr('Abbrechen')),
        ),
        TextButton(
          key: const ValueKey('meme-motion-gif'),
          onPressed: () => Navigator.pop(context, MemeMotion.gif),
          child: Text(context.tr('Als GIF')),
        ),
        FilledButton(
          key: const ValueKey('meme-motion-mp4'),
          autofocus: true,
          onPressed: () => Navigator.pop(context, MemeMotion.mp4),
          child: Text(context.tr('Als Video')),
        ),
      ],
    ),
  );
}

/// What the two formats are good for.
const memeMotionHint =
    'Das Video (MP4) ist scharf und klein. Ein GIF ist viel größer und gröber, läuft aber auch dort von selbst, wo Videos erst angetippt werden müssen.';

/// Saves the meme of [result]; a moving one as the person chooses.
Future<void> saveMemeResult(
  BuildContext context, {
  required MemeResult result,
  required GameState game,
  required int round,
  required int place,
}) async {
  final moves = await _resultMoves(result, game.meme);
  if (!context.mounted) return;
  final motion = moves ? await askMemeMotion(context) : MemeMotion.mp4;
  if (motion == null) return;
  final file = await renderMemeResultFile(result, game.meme, motion: motion);
  if (!context.mounted) return;
  if (file == null) {
    _tell(context, context.tr('Diese Vorlage fehlt auf diesem Gerät.'));
    return;
  }
  final saved = await saveMemeFile(
    memeResultFileName(
      round,
      place,
      game.players[result.authorId]?.name ?? result.authorId,
      extension: file.extension,
    ),
    file.bytes,
    mimeType: file.mimeType,
    dialogTitle: context.tr('Meme speichern'),
  );
  if (saved && context.mounted) {
    _tell(context, context.tr(memeSavedText(file)));
  }
}

/// Saves every meme of the party as a ZIP; moving ones as the person chooses.
Future<void> exportMemeParty(BuildContext context, GameState game) async {
  var moves = false;
  for (final result in (game.meme?.history ?? const []).expand((r) => r)) {
    if (moves = await _resultMoves(result, game.meme)) break;
  }
  if (!context.mounted) return;
  final motion = moves ? await askMemeMotion(context) : MemeMotion.mp4;
  if (motion == null) return;
  final export = await memePartyZip(game, motion: motion);
  if (!context.mounted) return;
  if (export.count == 0) {
    _tell(context, context.tr('Keine Memes zum Exportieren.'));
    return;
  }
  final saved = await saveMemeFile(
    timestampedFileName('meme-party', '.zip'),
    export.zip,
    mimeType: 'application/zip',
    dialogTitle: context.tr('Alle Memes exportieren'),
  );
  if (!saved || !context.mounted) return;
  _tell(
    context,
    [
      export.missing == 0
          ? context.tr('{0} Memes exportiert.', [export.count])
          : context.tr(
              '{0} Memes exportiert, {1} fehlen (Vorlage nicht auf diesem Gerät).',
              [export.count, export.missing],
            ),
      if (export.frozen > 0)
        context.tr('{0} davon nur als Standbild.', [export.frozen]),
      if (export.noVideo > 0)
        context.tr(
          '{0} davon als GIF, ein Video ließ sich hier nicht erstellen.',
          [export.noVideo],
        ),
    ].join(' '),
  );
}

/// The button that exports every meme of the party.
class MemeExportAllButton extends StatefulWidget {
  /// Creates the button for [game].
  const MemeExportAllButton({required this.game, super.key});

  final GameState game;

  @override
  State<MemeExportAllButton> createState() => _MemeExportAllButtonState();
}

class _MemeExportAllButtonState extends State<MemeExportAllButton> {
  bool busy = false;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    key: const ValueKey('meme-export-all'),
    onPressed: busy || (widget.game.meme?.history.isEmpty ?? true)
        ? null
        : () async {
            setState(() => busy = true);
            try {
              await exportMemeParty(context, widget.game);
            } finally {
              if (mounted) setState(() => busy = false);
            }
          },
    icon: busy
        ? const SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : const Icon(Icons.folder_zip_outlined),
    label: Text(context.tr('Alle Memes exportieren (ZIP)')),
  );
}
