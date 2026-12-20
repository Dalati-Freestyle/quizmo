/// The host offers remote controls (#98): link and QR code for a phone,
/// rights, connected co-hosts and revoking the access.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/engine/quiz_engine_bloc.dart';
import '../cohost/cohost_launch.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';

class CoHostAccessPanel extends StatefulWidget {
  const CoHostAccessPanel({required this.engine, this.joinUri, super.key});

  final QuizEngineBloc engine;

  /// Address players use; the co-host link is built on it. `null` while the
  /// server is not running.
  final Uri? joinUri;

  @override
  State<CoHostAccessPanel> createState() => _CoHostAccessPanelState();
}

class _CoHostAccessPanelState extends State<CoHostAccessPanel> {
  StreamSubscription<void>? _changes;

  CoHostRegistry get _registry => widget.engine.coHosts;

  @override
  void initState() {
    super.initState();
    _changes = _registry.changes.listen((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _changes?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final token = _registry.token;
    final join = widget.joinUri;
    final link = token == null || join == null
        ? null
        : coHostLinkFor(join, token);
    return Padding(
      padding: const EdgeInsets.only(top: QuizmoSpace.sm),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: ExpansionTile(
          key: const ValueKey('cohost-access'),
          // A card of its own below the panel: same surface, same inset.
          tilePadding: const EdgeInsets.symmetric(horizontal: QuizmoSpace.lg),
          childrenPadding: const EdgeInsets.fromLTRB(
            QuizmoSpace.lg,
            0,
            QuizmoSpace.lg,
            QuizmoSpace.lg,
          ),
          shape: const Border(),
          collapsedShape: const Border(),
          leading: const Icon(Icons.phonelink_ring_outlined),
          title: Text(context.tr('Co-Host (Handy als Fernbedienung)')),
          subtitle: Text(
            token == null
                ? context.tr('Kein Zugang freigegeben')
                : context.tr('{0} verbunden', [_registry.devices.length]),
          ),
          children: [
            SegmentedButton<CoHostRights>(
              segments: [
                ButtonSegment(
                  value: CoHostRights.flow,
                  label: Text(context.tr('Nur Ablauf')),
                ),
                ButtonSegment(
                  value: CoHostRights.corrections,
                  label: Text(context.tr('Auch Punkte')),
                ),
              ],
              selected: {_registry.rights},
              onSelectionChanged: (rights) => _registry.grant(rights.single),
            ),
            const SizedBox(height: QuizmoSpace.sm),
            if (token == null)
              FilledButton.icon(
                key: const ValueKey('cohost-grant'),
                onPressed: join == null
                    ? null
                    : () => _registry.grant(_registry.rights),
                icon: const Icon(Icons.qr_code),
                label: Text(context.tr('Co-Host-Link erstellen')),
              )
            else if (link != null) ...[
              // A QR code stays black on white, whatever the theme.
              Center(
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(QuizmoRadius.sm),
                  ),
                  padding: const EdgeInsets.all(QuizmoSpace.sm),
                  child: QrImageView(data: link.toString(), size: 180),
                ),
              ),
              const SizedBox(height: QuizmoSpace.sm),
              SelectableText(
                link.toString(),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Row(
                children: [
                  TextButton.icon(
                    onPressed: () =>
                        Clipboard.setData(ClipboardData(text: link.toString())),
                    icon: const Icon(Icons.copy),
                    label: Text(context.tr('Kopieren')),
                  ),
                  const Spacer(),
                  // Cuts every co-host off: quiet, and in the error colour.
                  TextButton.icon(
                    key: const ValueKey('cohost-revoke'),
                    style: TextButton.styleFrom(
                      foregroundColor: Theme.of(context).colorScheme.error,
                    ),
                    onPressed: _registry.revoke,
                    icon: const Icon(Icons.block),
                    label: Text(context.tr('Zugang widerrufen')),
                  ),
                ],
              ),
              Text(
                context.tr(
                  'Wer diesen Link hat, steuert das Spiel mit. Er gilt bis zum Widerrufen; danach braucht jedes Gerät einen neuen Link.',
                ),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            for (final device in _registry.devices)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.smartphone),
                title: Text(device.name),
                subtitle: Text(
                  context.tr('verbunden seit {0}', [
                    TimeOfDay.fromDateTime(device.since.toLocal())
                        .format(context),
                  ]),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
