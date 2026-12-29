/// What a TV shows in front of an encrypted room (#228): its own code, which
/// somebody in the room reads with Quizmo. A TV can neither paste nor take
/// photos.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/crypto/session_code.dart';
import '../../core/net/room_keys.dart';
import '../../core/net/screen_handover.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import '../room_code/room_code_actions.dart';
import '../room_code/room_code_card.dart';

/// Shows the TV code and waits for the key.
class TvCodePanel extends StatefulWidget {
  /// Creates the panel for [room]; [onKey] runs when the key is there.
  const TvCodePanel({required this.room, required this.onKey, super.key});

  /// Address of the room.
  final Uri room;

  /// See the constructor.
  final VoidCallback onKey;

  @override
  State<TvCodePanel> createState() => _TvCodePanelState();
}

class _TvCodePanelState extends State<TvCodePanel> {
  late final _code = ScreenCode.random(
    server: Uri.parse(widget.room.origin),
    room: widget.room.pathSegments[1],
  );
  late final _waiter = ScreenWaiter(
    _code,
    onKey: (key) async {
      await RoomKeys.keep(widget.room, key);
      if (mounted) widget.onKey();
    },
  );

  @override
  void initState() {
    super.initState();
    _waiter;
  }

  @override
  void dispose() {
    _waiter.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget step(int number, String text) => Padding(
      padding: const EdgeInsets.only(bottom: QuizmoSpace.md),
      child: Text('$number. $text', style: const TextStyle(fontSize: 26)),
    );
    return FittedBox(
      child: Container(
        key: const ValueKey('tv-code'),
        width: 1180,
        padding: const EdgeInsets.all(40),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(QuizmoRadius.xl),
        ),
        child: Row(
          children: [
            SessionCodePicture(
              _code,
              label: context.tr('QR-Code dieses TVs'),
              size: 400,
            ),
            const SizedBox(width: 48),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    context.tr('TV verbinden'),
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontSize: 44,
                    ),
                  ),
                  const SizedBox(height: QuizmoSpace.lg),
                  step(
                    1,
                    context.tr(
                      'Fotografiere diesen Code mit einem Handy, das schon im Raum ist, oder mach einen Screenshot.',
                    ),
                  ),
                  step(
                    2,
                    context.tr(
                      'Tippe dort in Quizmo auf „TV verbinden“ und wähle das Bild aus.',
                    ),
                  ),
                  step(3, context.tr('Vergleiche diese Nummer:')),
                  Text(
                    _code.checkNumber,
                    key: const ValueKey('tv-code-number'),
                    style: theme.textTheme.headlineLarge?.copyWith(
                      fontSize: 56,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: QuizmoSpace.lg),
                  TextButton.icon(
                    onPressed: () async {
                      final entered = await enterRoomCode(
                        context,
                        room: widget.room,
                      );
                      if (entered != null && mounted) widget.onKey();
                    },
                    icon: const Icon(Icons.content_paste),
                    label: Text(context.tr('Raum-Code einfügen')),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
