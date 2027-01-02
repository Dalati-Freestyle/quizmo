/// What people do with the codes of an encrypted room (#228): enter the room
/// code, pass it on, let a TV in.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/crypto/session_code.dart';
import '../../core/net/room_keys.dart';
import '../../core/net/screen_handover.dart';
import '../../core/net/session_uri.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import 'read_code_dialog.dart';
import 'room_code_card.dart';

/// Whether a device needs the room code before it can enter [room].
bool lacksRoomCode(Uri? room) =>
    room != null && saysSealed(room) && RoomKeys.of(room) == null;

/// Asks for the room code and keeps its key. With [room] only the code of
/// that room fits; without one the code itself names the server and the room.
/// Returns the address of the room, `null` when nobody entered a code.
Future<Uri?> enterRoomCode(BuildContext context, {Uri? room}) async {
  final code = await showReadCodeDialog<RoomCode>(
    context,
    title: context.tr('Raum-Code einfügen'),
    explanation: context.tr(
      'Der Raum ist verschlüsselt. Die Spielleitung zeigt dir den Raum-Code als QR-Code.',
    ),
    check: (code) =>
        room == null ||
            code.server.origin == room.origin &&
                code.room == room.pathSegments[1]
        ? null
        : 'Dieser Raum-Code gehört zu einem anderen Raum. Lass dir den aktuellen Code geben.',
  );
  if (code == null) return null;
  final address = switch (room) {
    null => code.server.replace(
      path: '/rooms/${code.room}',
      queryParameters: {
        kAccessKeyParameter: ?code.access,
        kSealedParameter: '1',
      },
    ),
    // The server asks for the key that the address lacks.
    _
        when code.access != null &&
            !room.queryParameters.containsKey(kAccessKeyParameter) =>
      room.replace(
        queryParameters: {
          ...room.queryParameters,
          kAccessKeyParameter: code.access!,
        },
      ),
    _ => room,
  };
  await RoomKeys.keep(address, code.key);
  return address;
}

/// Lets a TV into the encrypted [room]: reads its code, asks after the check
/// number and sends it the key.
Future<void> connectScreen(BuildContext context, Uri room) async {
  final key = RoomKeys.of(room);
  if (key == null) return;
  final code = await showReadCodeDialog<ScreenCode>(
    context,
    title: context.tr('TV verbinden'),
    explanation: context.tr(
      'Öffne den TV-Link auf dem TV. Er zeigt dann einen QR-Code, den du hier einliest.',
    ),
    check: (code) =>
        code.server.origin == room.origin && code.room == room.pathSegments[1]
        ? null
        : 'Dieser TV gehört zu einem anderen Raum. Öffne auf ihm den TV-Link dieses Raums.',
  );
  if (code == null || !context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (_) => _ConfirmScreen(code: code, room: room),
  );
}

class _ConfirmScreen extends StatefulWidget {
  const _ConfirmScreen({required this.code, required this.room});

  final ScreenCode code;
  final Uri room;

  @override
  State<_ConfirmScreen> createState() => _ConfirmScreenState();
}

class _ConfirmScreenState extends State<_ConfirmScreen> {
  bool _busy = false;
  ScreenSendResult? _result;

  Future<void> _send() async {
    final key = RoomKeys.of(widget.room);
    if (key == null) return;
    setState(() {
      _busy = true;
      _result = null;
    });
    final result = await sendKeyToScreen(widget.code, key);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _result = result;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sent = _result == ScreenSendResult.sent;
    return AlertDialog(
      title: Text(context.tr(sent ? 'TV verbunden' : 'Diesen TV verbinden?')),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (sent)
              Row(
                children: [
                  Icon(
                    Icons.check_circle,
                    color: QuizmoColors.of(context).success,
                  ),
                  const SizedBox(width: QuizmoSpace.sm),
                  Expanded(
                    child: Text(
                      context.tr('Der TV zeigt das Spiel gleich an.'),
                    ),
                  ),
                ],
              )
            else ...[
              Text(
                context.tr(
                  'Vergleiche die Nummer mit der auf dem TV. Stimmt sie nicht, ist es ein fremder TV: Dann brich ab.',
                ),
              ),
              const SizedBox(height: QuizmoSpace.lg),
              Text(
                widget.code.checkNumber,
                key: const ValueKey('tv-check-number'),
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: QuizmoSpace.lg),
              Text(
                context.tr(
                  'Er sieht dann alles, was in diesem Raum auf einem TV erscheint ({0}).',
                  [widget.room.host],
                ),
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (_result case ScreenSendResult.gone || ScreenSendResult.failed)
              Padding(
                padding: const EdgeInsets.only(top: QuizmoSpace.md),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    context.tr(
                      _result == ScreenSendResult.gone
                          ? 'Dieser TV wartet nicht mehr. Lies den Code neu ein, den er jetzt zeigt.'
                          : 'Der Server ist nicht erreichbar. Versuch es noch einmal.',
                    ),
                    key: const ValueKey('tv-connect-problem'),
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
              ),
          ],
        ),
      ),
      actions: [
        if (!sent)
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(context.tr('Cancel')),
          ),
        FilledButton(
          key: const ValueKey('tv-connect'),
          onPressed: _busy
              ? null
              : sent
              ? () => Navigator.of(context).pop()
              : () => unawaited(_send()),
          child: Text(context.tr(sent ? 'Fertig' : 'TV verbinden')),
        ),
      ],
    );
  }
}

/// The room code with „TV verbinden“, for a player who passes it on.
Future<void> showRoomCode(BuildContext context, Uri room) {
  final code = roomCodeOf(room);
  if (code == null) return Future.value();
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(child: RoomCodeCard(code)),
      ),
      actions: [
        TextButton.icon(
          onPressed: () {
            Navigator.of(dialogContext).pop();
            unawaited(connectScreen(context, room));
          },
          icon: const Icon(Icons.tv),
          label: Text(dialogContext.tr('TV verbinden')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: Text(dialogContext.tr('Schließen')),
        ),
      ],
    ),
  );
}
