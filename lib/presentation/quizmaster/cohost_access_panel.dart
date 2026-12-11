/// The host offers remote controls (#98): link and QR code for a phone,
/// rights, connected co-hosts and revoking the access.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/engine/quiz_engine_bloc.dart';
import '../cohost/cohost_launch.dart';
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
    return ExpansionTile(
      key: const ValueKey('cohost-access'),
      tilePadding: EdgeInsets.zero,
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
        const SizedBox(height: 8),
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
          Center(
            child: Container(
              color: Colors.white,
              padding: const EdgeInsets.all(8),
              child: QrImageView(data: link.toString(), size: 180),
            ),
          ),
          SelectableText(link.toString()),
          Row(
            children: [
              TextButton.icon(
                onPressed: () =>
                    Clipboard.setData(ClipboardData(text: link.toString())),
                icon: const Icon(Icons.copy),
                label: Text(context.tr('Kopieren')),
              ),
              const Spacer(),
              TextButton.icon(
                key: const ValueKey('cohost-revoke'),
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
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        for (final device in _registry.devices)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.smartphone),
            title: Text(device.name),
            subtitle: Text(
              context.tr('verbunden seit {0}', [
                TimeOfDay.fromDateTime(device.since.toLocal()).format(context),
              ]),
            ),
          ),
      ],
    );
  }
}
