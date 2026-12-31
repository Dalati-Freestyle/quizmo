/// Local network or own server: where the next room of this app opens
/// (#229). Shown while no room is open; the choice holds for the lobby.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../common/quizmo_theme.dart';
import '../../l10n/app_localizations.dart';
import 'internet_host_dialog.dart';
import 'internet_host_store.dart';

/// The choice with the way to the server's settings.
class HostPlacePicker extends StatefulWidget {
  /// Creates the picker; [enabled] is `false` while a room opens.
  const HostPlacePicker({this.enabled = true, super.key});

  /// Whether the choice can be changed now.
  final bool enabled;

  @override
  State<HostPlacePicker> createState() => _HostPlacePickerState();
}

class _HostPlacePickerState extends State<HostPlacePicker> {
  final _store = InternetHostStore.instance;

  @override
  void initState() {
    super.initState();
    unawaited(_store.load());
  }

  Future<void> _choose(bool onServer) async {
    if (onServer && _store.value.value.origin == null) {
      await showInternetHostDialog(context);
      if (_store.value.value.origin == null) return;
    }
    try {
      await _store.save(_store.value.value.withPlace(onServer: onServer));
    } on Object {
      // Counts for this run of the app.
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: _store.value,
    builder: (context, config, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<bool>(
          key: const ValueKey('host-place'),
          segments: [
            ButtonSegment(
              value: false,
              icon: const Icon(Icons.wifi),
              label: Text(context.tr('Lokales Netz')),
            ),
            ButtonSegment(
              value: true,
              icon: const Icon(Icons.public),
              label: Text(context.tr('Eigener Server')),
            ),
          ],
          selected: {config.onServer},
          onSelectionChanged: widget.enabled
              ? (value) => unawaited(_choose(value.single))
              : null,
        ),
        if (config.onServer)
          TextButton.icon(
            key: const ValueKey('host-place-server'),
            onPressed: widget.enabled
                ? () => unawaited(showInternetHostDialog(context))
                : null,
            icon: const Icon(Icons.settings_outlined),
            label: Text(
              config.origin?.host ?? context.tr('Eigener Quizmo-Server'),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        const SizedBox(height: QuizmoSpace.sm),
      ],
    ),
  );
}
