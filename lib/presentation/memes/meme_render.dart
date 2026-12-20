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
import '../../core/models/models.dart';
import '../l10n/app_localizations.dart';
import 'meme_file_transfer.dart';
import 'meme_library_access.dart';
import 'meme_server_access.dart';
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
  final image = await recorder.endRecording().toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

/// A meme ready to be saved: its bytes, file ending and type. [frozen] when
/// the template moves but only a still picture could be made of it (#217).
typedef MemeFile = ({
  Uint8List bytes,
  String extension,
  String mimeType,
  bool frozen,
});

MemeFile _gif(Uint8List bytes) =>
    (bytes: bytes, extension: 'gif', mimeType: 'image/gif', frozen: false);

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

/// The meme in the format of its template (#147): an animated GIF template
/// or WebP gives an animated GIF with the texts on every frame, a video as
/// well where the device can read its frames ([canReadVideoFrames]);
/// everything else is a PNG. A template that moves but could not be animated
/// is marked as `frozen`, so the person is told (#217).
Future<MemeFile> renderMemeFile({
  required MemeImage template,
  required List<MemeTextBox> boxes,
  List<String> texts = const [],
  List<MemeExtraText> extras = const [],
  Set<int> removedBoxes = const {},
  MemeCrop? crop,
}) async {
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
        if (gif != null) return _gif(gif);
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
        if (gif != null) return _gif(gif);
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
        if (gif != null) return _gif(gif);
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
  );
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

/// [result] as a file in the format of its template ([renderMemeFile]).
Future<MemeFile?> renderMemeResultFile(
  MemeResult result,
  MemeState? meme,
) async {
  final template = await _resultTemplate(result, meme);
  if (template == null) return null;
  return renderMemeFile(
    template: template,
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
  final library = await MemeLibraryAccess.instance.load();
  final id = result.entry.imageId;
  final known = meme?.templates[id];
  var template = library.images[id];
  // Pictures from the LAN host while it streams (#211), else the server.
  final source = (meme?.streamed ?? false)
      ? MemeServerAccess.lanParty
      : (meme?.usesServerSets ?? false)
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

/// Every meme of [game]'s Meme-Party in one ZIP, round by round, each in the
/// format of its template (animated GIF or PNG, #147);
/// memes whose template this device lacks are left out (counted in
/// `missing`), and `frozen` counts moving templates saved as a still.
Future<({Uint8List zip, int count, int missing, int frozen})> memePartyZip(
  GameState game,
) async {
  final meme = game.meme;
  final archive = Archive();
  var count = 0;
  var missing = 0;
  var frozen = 0;
  for (final (roundIndex, round) in (meme?.history ?? const []).indexed) {
    for (final (index, result) in round.indexed) {
      final file = await renderMemeResultFile(result, meme);
      if (file == null) {
        missing++;
        continue;
      }
      if (file.frozen) frozen++;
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
  );
}

void _tell(BuildContext context, String message) =>
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(message)));

/// What to say after saving [file]: a still of a moving template says so.
String memeSavedText(MemeFile file) => file.frozen
    ? 'Als Standbild gespeichert. Die Animation ließ sich hier nicht erstellen.'
    : 'Meme gespeichert.';

/// Saves the meme of [result] in the format of its template (#147).
Future<void> saveMemeResult(
  BuildContext context, {
  required MemeResult result,
  required GameState game,
  required int round,
  required int place,
}) async {
  final file = await renderMemeResultFile(result, game.meme);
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

/// Saves every meme of the party as a ZIP (animated GIFs and PNGs).
Future<void> exportMemeParty(BuildContext context, GameState game) async {
  final export = await memePartyZip(game);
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
