/// The owner shares the open quiz for editing together (#93): a session of
/// the owner's app; it ends when the owner stops sharing or leaves the
/// editor, and with it every invitation link.
library;

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../backend/collab/collab_server.dart';
import '../../../core/collab/collab_hub.dart';
import '../../../core/collab/collab_session.dart';
import '../../../core/data/quiz_repository.dart';
import '../../common/bundled_web_client.dart';
import '../../l10n/app_localizations.dart';
import 'collab_links.dart';
import 'quiz_editor_cubit.dart';

final class CollabOwner {
  CollabOwner({
    required this.cubit,
    required this.repository,
    this.ownerName = 'Spielleitung',
  });

  final QuizEditorCubit cubit;
  final QuizRepository repository;
  final String ownerName;
  late final CollabSession session = CollabSession(
    cubit.state.draft,
    ownerName: ownerName,
  );
  late final String token = [
    for (var i = 0; i < 16; i++)
      Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
  late final CollabHub hub = CollabHub(session: session, token: token);
  CollabTransport? _transport;
  StreamSubscription<Object?>? _autosave;
  List<Uri> links = const [];

  bool get running => _transport != null;

  Future<void> start() async {
    final transport = createCollabTransport(
      hub,
      webClient: kIsWeb ? null : bundledWebClient(),
    );
    final bases = await transport.start();
    _transport = transport;
    links = [for (final base in bases) collabLinkFor(base, token)];
    cubit.attachLink(OwnerEditorLink(session));
    // The others' changes are kept right away (a valid quiz only).
    _autosave = session.changes
        .where((change) => change.byClient != collabOwnerId)
        .listen((change) async {
          if (change.quiz.validationErrors().isEmpty) {
            try {
              await repository.save(change.quiz);
            } on Object {
              // Saved with the next valid change or by the owner.
            }
          }
        });
  }

  /// Ends the session: every link stops working.
  Future<void> stop() async {
    await _autosave?.cancel();
    await _transport?.stop();
    _transport = null;
    if (!cubit.isClosed) cubit.attachLink(null);
    await session.close();
  }
}

/// Link, QR code, who takes part, and ending the session.
class CollabShareDialog extends StatefulWidget {
  const CollabShareDialog({
    required this.owner,
    required this.onStop,
    super.key,
  });

  final CollabOwner owner;
  final Future<void> Function() onStop;

  @override
  State<CollabShareDialog> createState() => _CollabShareDialogState();
}

class _CollabShareDialogState extends State<CollabShareDialog> {
  String? _error;
  bool _starting = false;

  @override
  void initState() {
    super.initState();
    if (!widget.owner.running) unawaited(_start());
  }

  Future<void> _start() async {
    setState(() => _starting = true);
    try {
      await widget.owner.start();
    } on Object catch (error) {
      _error = '$error';
    }
    if (mounted) setState(() => _starting = false);
  }

  @override
  Widget build(BuildContext context) {
    final owner = widget.owner;
    final link = owner.links.firstOrNull;
    return AlertDialog(
      title: Text(context.tr('Gemeinsam bearbeiten')),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_starting) const Center(child: CircularProgressIndicator()),
              if (_error case final error?) Text(error),
              if (link != null) ...[
                Text(
                  context.tr(
                    'Wer diesen Link öffnet, bearbeitet das Quiz mit (alle Rechte außer die Sitzung zu beenden) und sieht dabei die Lösungen. Eine geöffnete Frage ist für die anderen gesperrt. Der Link gilt, bis du die Bearbeitung beendest oder den Editor verlässt.',
                  ),
                ),
                const SizedBox(height: 12),
                Center(
                  child: Container(
                    color: Colors.white,
                    padding: const EdgeInsets.all(8),
                    child: QrImageView(data: link.toString(), size: 200),
                  ),
                ),
                SelectableText(link.toString()),
                TextButton.icon(
                  onPressed: () =>
                      Clipboard.setData(ClipboardData(text: link.toString())),
                  icon: const Icon(Icons.copy),
                  label: Text(context.tr('Kopieren')),
                ),
                if (owner.links.length > 1)
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: Text(context.tr('Andere Adressen')),
                    children: [
                      for (final other in owner.links.skip(1))
                        SelectableText(other.toString()),
                    ],
                  ),
                const Divider(),
                StreamBuilder<void>(
                  stream: owner.session.states,
                  builder: (context, _) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final participant in owner.session.participants)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            participant.connected
                                ? Icons.person
                                : Icons.person_off_outlined,
                          ),
                          title: Text(participant.name),
                          subtitle: Text(
                            participant.connected
                                ? context.tr('verbunden')
                                : context.tr('getrennt'),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (owner.running)
          TextButton(
            key: const ValueKey('collab-stop'),
            onPressed: () async {
              await widget.onStop();
              if (context.mounted) Navigator.of(context).pop();
            },
            child: Text(context.tr('Bearbeitung beenden')),
          ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.tr('Schließen')),
        ),
      ],
    );
  }
}
