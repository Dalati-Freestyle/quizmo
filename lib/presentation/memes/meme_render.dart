/// Memes as plain pictures (#116): the template and its texts drawn into
/// one PNG, laid out like [MemeView] does on screen, to save a single meme
/// or export every meme of the party as a ZIP.
library;

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';

import '../../core/data/export_names.dart';
import '../../core/models/models.dart';
import '../l10n/app_localizations.dart';
import 'meme_file_transfer.dart';
import 'meme_library_access.dart';
import 'meme_server_access.dart';
import 'meme_view.dart';

/// Longest side of a rendered meme in pixels; larger templates are scaled
/// down, smaller ones keep their size.
const memeRenderMaxSide = 2048;

/// [template] (with bytes) with [texts] in [boxes] and the [extras] as one
/// PNG. A GIF gives its first frame, a video its poster (or a grey area
/// without one).
Future<Uint8List> renderMemePng({
  required MemeImage template,
  required List<MemeTextBox> boxes,
  List<String> texts = const [],
  List<MemeExtraText> extras = const [],
  int maxSide = memeRenderMaxSide,
}) async {
  await ensureMemeFonts();
  ui.Image? picture;
  if (template.stillBytes case final bytes?) {
    final codec = await ui.instantiateImageCodec(bytes);
    picture = (await codec.getNextFrame()).image;
    codec.dispose();
  }
  final ratio = template.asset.aspectRatio ?? 4 / 3;
  final (sourceWidth, sourceHeight) = picture == null
      ? (1280.0, 1280 / ratio)
      : (picture.width.toDouble(), picture.height.toDouble());
  final scale = math.min(1.0, maxSide / math.max(sourceWidth, sourceHeight));
  final size = Size(
    (sourceWidth * scale).roundToDouble(),
    (sourceHeight * scale).roundToDouble(),
  );
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder, Offset.zero & size);
  if (picture != null) {
    canvas.drawImageRect(
      picture,
      Rect.fromLTWH(0, 0, sourceWidth, sourceHeight),
      Offset.zero & size,
      Paint()..filterQuality = FilterQuality.high,
    );
    picture.dispose();
  } else {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.grey);
  }
  for (final (box, text) in [
    for (final (index, box) in boxes.indexed)
      (
        box,
        index < texts.length && texts[index].trim().isNotEmpty
            ? texts[index]
            : box.defaultText,
      ),
    for (final extra in extras) (extra.box, extra.text),
  ]) {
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
  final library = await MemeLibraryAccess.instance.load();
  final id = result.entry.imageId;
  final known = meme?.templates[id];
  var template = library.images[id];
  if (template?.asset.data == null && (meme?.usesServerSets ?? false)) {
    try {
      template = await MemeServerAccess.instance.loadPicture(
        id,
        template: known,
      );
    } on Object {
      template = null;
    }
  }
  if (template == null || template.asset.data == null) return null;
  return renderMemePng(
    template: template,
    boxes: result.boxes.isNotEmpty
        ? result.boxes
        : (known ?? template).effectiveBoxes,
    texts: result.entry.texts,
    extras: result.entry.extras,
  );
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
String memeResultFileName(int round, int place, String authorName) =>
    'runde-${'$round'.padLeft(2, '0')}-platz-$place-'
    '${memeFileStem(authorName)}.png';

/// Every meme of [game]'s Meme-Party as PNGs in one ZIP, round by round;
/// memes whose template this device lacks are left out (counted in
/// `missing`).
Future<({Uint8List zip, int count, int missing})> memePartyZip(
  GameState game,
) async {
  final meme = game.meme;
  final archive = Archive();
  var count = 0;
  var missing = 0;
  for (final (roundIndex, round) in (meme?.history ?? const []).indexed) {
    for (final (index, result) in round.indexed) {
      final png = await renderMemeResult(result, meme);
      if (png == null) {
        missing++;
        continue;
      }
      archive.addFile(
        ArchiveFile.bytes(
          memeResultFileName(
            roundIndex + 1,
            index + 1,
            game.players[result.authorId]?.name ?? result.authorId,
          ),
          png,
        ),
      );
      count++;
    }
  }
  return (
    zip: Uint8List.fromList(ZipEncoder().encode(archive)),
    count: count,
    missing: missing,
  );
}

void _tell(BuildContext context, String message) =>
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(message)));

/// Saves the meme of [result] as a PNG.
Future<void> saveMemeResult(
  BuildContext context, {
  required MemeResult result,
  required GameState game,
  required int round,
  required int place,
}) async {
  final png = await renderMemeResult(result, game.meme);
  if (!context.mounted) return;
  if (png == null) {
    _tell(context, context.tr('Diese Vorlage fehlt auf diesem Gerät.'));
    return;
  }
  final saved = await saveMemeFile(
    memeResultFileName(
      round,
      place,
      game.players[result.authorId]?.name ?? result.authorId,
    ),
    png,
    mimeType: 'image/png',
    dialogTitle: context.tr('Meme speichern'),
  );
  if (saved && context.mounted) _tell(context, context.tr('Meme gespeichert.'));
}

/// Saves every meme of the party as a ZIP of PNGs.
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
    export.missing == 0
        ? context.tr('{0} Memes exportiert.', [export.count])
        : context.tr(
            '{0} Memes exportiert, {1} fehlen (Vorlage nicht auf diesem Gerät).',
            [export.count, export.missing],
          ),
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
