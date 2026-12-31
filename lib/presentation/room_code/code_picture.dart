/// A code of Quizmo as a QR code, with the ways to pass it on (#228).
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../common/clipboard_picture.dart';
import '../common/qr_picture.dart';
import '../common/quizmo_theme.dart';
import '../common/save_file.dart';
import '../l10n/app_localizations.dart';
import '../memes/meme_share.dart';

/// A QR code, black on white whatever the theme.
class CodePicture extends StatelessWidget {
  /// Creates the picture.
  const CodePicture(
    this.text, {
    required this.label,
    this.size = 220,
    super.key,
  });

  /// What it carries.
  final String text;

  /// What a screen reader says.
  final String label;

  /// Side of the code without its frame.
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    image: true,
    child: ExcludeSemantics(
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(QuizmoRadius.sm),
        ),
        padding: EdgeInsets.all(size * 0.08),
        child: QrImageView(data: text, size: size, padding: EdgeInsets.zero),
      ),
    ),
  );
}

/// Copies, shares and saves a code, as a picture or as text. The messages are
/// German keys.
class CodePassingButtons extends StatelessWidget {
  /// Creates the buttons.
  const CodePassingButtons(
    this.text, {
    required this.fileName,
    required this.keyPrefix,
    required this.copied,
    required this.copiedText,
    required this.saved,
    required this.notSaved,
    super.key,
  });

  /// The code.
  final String text;

  /// Name of the picture.
  final String fileName;

  /// The keys of the buttons start with it.
  final String keyPrefix;

  /// The picture is in the clipboard.
  final String copied;

  /// The text is in the clipboard.
  final String copiedText;

  /// The picture was saved.
  final String saved;

  /// It was not.
  final String notSaved;

  Future<void> _run(
    BuildContext context,
    Future<bool> Function(Uint8List picture) action, {
    required String done,
    required String failed,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    final doneText = context.tr(done);
    final failedText = context.tr(failed);
    bool ok;
    try {
      ok = await action(await drawQrPicture(text));
    } on Object {
      ok = false;
    }
    messenger.showSnackBar(SnackBar(content: Text(ok ? doneText : failedText)));
  }

  Future<void> _share(BuildContext context) async {
    final box = context.findRenderObject() as RenderBox?;
    final failed = context.tr('Teilen hat nicht geklappt.');
    final messenger = ScaffoldMessenger.of(context);
    final result = await shareMemeFile(
      fileName,
      await drawQrPicture(text),
      mimeType: 'image/png',
      origin: box == null || !box.attached
          ? null
          : box.localToGlobal(Offset.zero) & box.size,
    );
    if (result == MemeShareOutcome.failed) {
      messenger.showSnackBar(SnackBar(content: Text(failed)));
    }
  }

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: QuizmoSpace.sm,
    runSpacing: QuizmoSpace.sm,
    children: [
      if (copiesPictures)
        FilledButton.tonalIcon(
          key: ValueKey('$keyPrefix-copy'),
          onPressed: () => unawaited(
            _run(
              context,
              copyPicture,
              done: copied,
              failed: 'Das Bild konnte nicht kopiert werden. Speichere es stattdessen.',
            ),
          ),
          icon: const Icon(Icons.content_copy),
          label: Text(context.tr('Als Bild kopieren')),
        ),
      if (canShareMemes)
        OutlinedButton.icon(
          key: ValueKey('$keyPrefix-share'),
          onPressed: () => unawaited(_share(context)),
          icon: const Icon(Icons.share_outlined),
          label: Text(context.tr('Teilen')),
        ),
      OutlinedButton.icon(
        key: ValueKey('$keyPrefix-save'),
        onPressed: () => unawaited(
          _run(
            context,
            (picture) => saveFile(fileName, picture, mimeType: 'image/png'),
            done: saved,
            failed: notSaved,
          ),
        ),
        icon: const Icon(Icons.download),
        label: Text(context.tr('Als Bild speichern')),
      ),
      TextButton.icon(
        key: ValueKey('$keyPrefix-text'),
        onPressed: () async {
          final messenger = ScaffoldMessenger.of(context);
          final done = context.tr(copiedText);
          await Clipboard.setData(ClipboardData(text: text));
          messenger.showSnackBar(SnackBar(content: Text(done)));
        },
        icon: const Icon(Icons.notes),
        label: Text(context.tr('Als Text kopieren')),
      ),
    ],
  );
}
