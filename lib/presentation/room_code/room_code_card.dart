/// The room code of an encrypted room (#228): a QR code that Quizmo reads out
/// of a picture. Shown by the host and by players who pass it on.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/crypto/session_code.dart';
import '../../core/net/room_keys.dart';
import '../common/clipboard_picture.dart';
import '../common/qr_picture.dart';
import '../common/quizmo_theme.dart';
import '../common/save_file.dart';
import '../l10n/app_localizations.dart';
import '../memes/meme_share.dart';

/// The code of the encrypted room behind [room], or `null` when this device
/// has no key for it.
RoomCode? roomCodeOf(Uri? room) {
  final key = room == null ? null : RoomKeys.of(room);
  return key == null
      ? null
      : RoomCode(
          server: Uri.parse(room!.origin),
          room: room.pathSegments[1],
          key: key,
        );
}

/// A QR code, black on white whatever the theme.
class SessionCodePicture extends StatelessWidget {
  /// Creates the picture.
  const SessionCodePicture(
    this.code, {
    required this.label,
    this.size = 220,
    super.key,
  });

  /// What it carries.
  final SessionCode code;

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
        child: QrImageView(
          data: code.text,
          size: size,
          padding: EdgeInsets.zero,
        ),
      ),
    ),
  );
}

/// Shows [code] with the ways to pass it on.
class RoomCodeCard extends StatelessWidget {
  /// Creates the card.
  const RoomCodeCard(this.code, {super.key});

  /// The code of the room.
  final RoomCode code;

  static const _fileName = 'quizmo-raum-code.png';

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
      ok = await action(await drawQrPicture(code.text));
    } on Object {
      ok = false;
    }
    messenger.showSnackBar(SnackBar(content: Text(ok ? doneText : failedText)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      key: const ValueKey('room-code'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            ExcludeSemantics(
              child: Icon(
                Icons.lock_outline,
                size: 20,
                color: QuizmoColors.of(context).success,
              ),
            ),
            const SizedBox(width: QuizmoSpace.sm),
            Expanded(
              child: Text(
                context.tr('Raum-Code'),
                style: theme.textTheme.titleMedium,
              ),
            ),
          ],
        ),
        const SizedBox(height: QuizmoSpace.xs),
        Text(
          context.tr(
            'Dieser Raum ist verschlüsselt. Wer mitspielen will, braucht den Einladungslink und diesen Code. Schick ihn am besten nicht über den Server, auf dem ihr spielt.',
          ),
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: QuizmoSpace.md),
        Center(
          child: SessionCodePicture(
            code,
            label: context.tr('QR-Code mit dem Raum-Code'),
          ),
        ),
        const SizedBox(height: QuizmoSpace.md),
        Text(
          context.tr(
            'Der Code wird in Quizmo eingelesen, nicht mit der Kamera-App: dort „Raum-Code einfügen“ wählen und das Bild einfügen oder aussuchen.',
          ),
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: QuizmoSpace.sm),
        Wrap(
          spacing: QuizmoSpace.sm,
          runSpacing: QuizmoSpace.sm,
          children: [
            if (copiesPictures)
              FilledButton.tonalIcon(
                key: const ValueKey('room-code-copy'),
                onPressed: () => unawaited(
                  _run(
                    context,
                    copyPicture,
                    done: 'Raum-Code als Bild kopiert.',
                    failed: 'Das Bild konnte nicht kopiert werden. Speichere es stattdessen.',
                  ),
                ),
                icon: const Icon(Icons.content_copy),
                label: Text(context.tr('Als Bild kopieren')),
              ),
            if (canShareMemes)
              OutlinedButton.icon(
                key: const ValueKey('room-code-share'),
                onPressed: () async {
                  final box = context.findRenderObject() as RenderBox?;
                  final failed = context.tr('Teilen hat nicht geklappt.');
                  final messenger = ScaffoldMessenger.of(context);
                  final result = await shareMemeFile(
                    _fileName,
                    await drawQrPicture(code.text),
                    mimeType: 'image/png',
                    origin: box == null || !box.attached
                        ? null
                        : box.localToGlobal(Offset.zero) & box.size,
                  );
                  if (result == MemeShareOutcome.failed) {
                    messenger.showSnackBar(SnackBar(content: Text(failed)));
                  }
                },
                icon: const Icon(Icons.share_outlined),
                label: Text(context.tr('Teilen')),
              ),
            OutlinedButton.icon(
              key: const ValueKey('room-code-save'),
              onPressed: () => unawaited(
                _run(
                  context,
                  (picture) =>
                      saveFile(_fileName, picture, mimeType: 'image/png'),
                  done: 'Raum-Code gespeichert.',
                  failed: 'Der Raum-Code wurde nicht gespeichert.',
                ),
              ),
              icon: const Icon(Icons.download),
              label: Text(context.tr('Als Bild speichern')),
            ),
            TextButton.icon(
              key: const ValueKey('room-code-text'),
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                final done = context.tr('Raum-Code als Text kopiert.');
                await Clipboard.setData(ClipboardData(text: code.text));
                messenger.showSnackBar(SnackBar(content: Text(done)));
              },
              icon: const Icon(Icons.notes),
              label: Text(context.tr('Als Text kopieren')),
            ),
          ],
        ),
      ],
    );
  }
}
