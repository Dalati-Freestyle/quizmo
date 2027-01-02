/// The room code of an encrypted room (#228): a QR code that Quizmo reads out
/// of a picture. Shown by the host and by players who pass it on.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/crypto/session_code.dart';
import '../../core/net/room_keys.dart';
import '../../core/net/session_uri.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import 'code_picture.dart';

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
          access: room.queryParameters[kAccessKeyParameter],
        );
}

/// Shows [code] with the ways to pass it on.
class RoomCodeCard extends StatelessWidget {
  /// Creates the card.
  const RoomCodeCard(this.code, {super.key});

  /// The code of the room.
  final RoomCode code;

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
            'Dieser Raum ist verschlüsselt. In der Quizmo-App genügt dieser Code zum Mitspielen, im Browser braucht man dazu den Einladungslink. Schick den Code am besten nicht über den Server, auf dem ihr spielt.',
          ),
          style: theme.textTheme.bodyMedium,
        ),
        const SizedBox(height: QuizmoSpace.md),
        Center(
          child: CodePicture(
            code.text,
            label: context.tr('QR-Code mit dem Raum-Code'),
          ),
        ),
        const SizedBox(height: QuizmoSpace.md),
        Text(
          context.tr(
            'Der Code wird in Quizmo eingelesen, nicht mit der Kamera-App: dort „Raum-Code einfügen“ wählen und den Code scannen oder ein Bild davon aussuchen.',
          ),
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: QuizmoSpace.sm),
        CodePassingButtons(
          code.text,
          fileName: 'quizmo-raum-code.png',
          keyPrefix: 'room-code',
          copied: 'Raum-Code als Bild kopiert.',
          copiedText: 'Raum-Code als Text kopiert.',
          saved: 'Raum-Code gespeichert.',
          notSaved: 'Der Raum-Code wurde nicht gespeichert.',
        ),
      ],
    );
  }
}
