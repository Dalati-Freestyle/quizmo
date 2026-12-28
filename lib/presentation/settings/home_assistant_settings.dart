/// Home Assistant connection of this host device (#111): address and
/// long-lived access token in the secure storage, never part of a quiz.
library;

import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/models/models.dart';
import '../../core/net/home_assistant.dart';
import '../l10n/app_localizations.dart';
import 'home_assistant_lights_dialog.dart';

class HomeAssistantStore {
  HomeAssistantStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  static const _key = 'quizmo.homeAssistant.v1';
  final FlutterSecureStorage _storage;

  Future<HomeAssistantConfig?> load() async {
    try {
      final raw = await _storage.read(key: _key);
      if (raw == null) return null;
      final json = jsonDecode(raw) as JsonMap;
      return HomeAssistantConfig(
        baseUri: Uri.parse(json.readString('url')),
        token: json.readString('token'),
        enabled: json.readBool('enabled', orElse: true),
      );
    } on Object {
      return null;
    }
  }

  Future<void> save(HomeAssistantConfig config) => _storage.write(
    key: _key,
    value: jsonEncode({
      'url': config.baseUri.toString(),
      'token': config.token,
      'enabled': config.enabled,
    }),
  );
}

/// Address, token and a test event.
class HomeAssistantDialog extends StatefulWidget {
  const HomeAssistantDialog({this.store, super.key});

  final HomeAssistantStore? store;

  @override
  State<HomeAssistantDialog> createState() => _HomeAssistantDialogState();
}

class _HomeAssistantDialogState extends State<HomeAssistantDialog> {
  late final HomeAssistantStore _store = widget.store ?? HomeAssistantStore();
  final _url = TextEditingController(text: 'http://homeassistant.local:8123');
  final _token = TextEditingController();
  bool _enabled = true;
  String? _status;

  @override
  void initState() {
    super.initState();
    _store.load().then((config) {
      if (config == null || !mounted) return;
      setState(() {
        _url.text = config.baseUri.toString();
        _token.text = config.token;
        _enabled = config.enabled;
      });
    });
  }

  @override
  void dispose() {
    _url.dispose();
    _token.dispose();
    super.dispose();
  }

  HomeAssistantConfig get _config => HomeAssistantConfig(
    baseUri: Uri.tryParse(_url.text.trim()) ?? Uri(),
    token: _token.text.trim(),
    enabled: _enabled,
  );

  Future<void> _test() async {
    setState(() => _status = context.tr('Sende Testereignis …'));
    final sender = HomeAssistantSender(_config);
    final error = await sender.test(const QuizmoEvent('quizmo_test'));
    sender.close();
    if (!mounted) return;
    setState(
      () => _status = error == null
          ? context.tr('Home Assistant hat „quizmo_test“ empfangen.')
          : context.tr('Fehlgeschlagen: {0}', [error]),
    );
  }

  /// Address and token look complete (the server decides whether they work).
  bool get _complete => HomeAssistantConfig(
    baseUri: _config.baseUri,
    token: _config.token,
  ).isUsable;

  Future<void> _openTokenPage() async {
    final page = _config.baseUri.resolve('/profile/security');
    var opened = false;
    try {
      opened = await launchUrl(page, mode: LaunchMode.externalApplication);
    } on Object {
      opened = false;
    }
    if (opened || !mounted) return;
    setState(
      () => _status = context.tr('Öffne diese Adresse im Browser: {0}', [page]),
    );
  }

  Future<void> _setUpLights() async {
    final config = HomeAssistantConfig(
      baseUri: _config.baseUri,
      token: _config.token,
    );
    await showDialog<void>(
      context: context,
      builder: (_) => HomeAssistantLightsDialog(
        config: config,
        // Lights without events would never do anything.
        onStored: () async {
          await _store.save(config);
          if (mounted) setState(() => _enabled = true);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Home Assistant'),
    content: SizedBox(
      width: 520,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              context.tr(
                'Lass Licht und Geräte auf das Quiz reagieren. Gesendet wird nur, was auch der TV zeigt, und nur von diesem Gerät im LAN.',
              ),
            ),
            SwitchListTile(
              key: const ValueKey('ha-enabled'),
              contentPadding: EdgeInsets.zero,
              title: Text(context.tr('Ereignisse senden')),
              value: _enabled,
              onChanged: (value) => setState(() => _enabled = value),
            ),
            TextField(
              key: const ValueKey('ha-url'),
              controller: _url,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: context.tr('Adresse von Home Assistant'),
              ),
            ),
            TextField(
              key: const ValueKey('ha-token'),
              controller: _token,
              onChanged: (_) => setState(() {}),
              obscureText: true,
              decoration: InputDecoration(
                labelText: context.tr('Langlebiges Zugriffstoken'),
                helperText: context.tr(
                  'Home Assistant → Profil → Sicherheit → Langlebige Zugriffstoken',
                ),
              ),
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                key: const ValueKey('ha-token-page'),
                onPressed: _config.baseUri.host.isEmpty ? null : _openTokenPage,
                icon: const Icon(Icons.open_in_new),
                label: Text(context.tr('Token in Home Assistant erstellen')),
              ),
            ),
            const SizedBox(height: 8),
            FilledButton.tonalIcon(
              key: const ValueKey('ha-lights'),
              onPressed: _complete ? _setUpLights : null,
              icon: const Icon(Icons.lightbulb_outline),
              label: Text(context.tr('Lichter einrichten')),
            ),
            const SizedBox(height: 8),
            if (_status case final status?) Text(status),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: _test, child: Text(context.tr('Testen'))),
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(context.tr('Abbrechen')),
      ),
      FilledButton(
        onPressed: () async {
          await _store.save(_config);
          if (context.mounted) Navigator.of(context).pop();
        },
        child: Text(context.tr('Speichern')),
      ),
    ],
  );
}
