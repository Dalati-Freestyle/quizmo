/// Sets up the own Quizmo server this app may host on (#229): address, check
/// and sign-in.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/net/app_sign_in.dart';
import '../../../core/net/relay_access.dart';
import '../../common/quizmo_theme.dart';
import '../../l10n/app_localizations.dart';
import '../../quizmaster/host_server_cubit.dart' show relayProbeMessage;
import 'internet_host_store.dart';
import 'sign_in_return.dart';

/// Opens the dialog.
Future<void> showInternetHostDialog(BuildContext context) => showDialog<void>(
  context: context,
  builder: (_) => const InternetHostDialog(),
);

/// Address, check and sign-in of the own server.
class InternetHostDialog extends StatefulWidget {
  /// Creates the dialog.
  const InternetHostDialog({
    this.probe = probeRelay,
    this.openPage,
    this.appLinks,
    super.key,
  });

  /// Asks the server (tests).
  final Future<RelayProbe> Function(RelayAccess access) probe;

  /// Opens the system browser (tests).
  final Future<bool> Function(Uri page)? openPage;

  /// Whether the browser comes back by link (tests); `null`: by platform.
  final bool? appLinks;

  @override
  State<InternetHostDialog> createState() => _InternetHostDialogState();
}

class _InternetHostDialogState extends State<InternetHostDialog> {
  final _store = InternetHostStore.instance;
  final _address = TextEditingController();
  final _user = TextEditingController();
  final _password = TextEditingController();

  /// What the server said to the address in the field.
  RelayProbe? _result;
  String? _error;
  bool _busy = false;

  /// The sign-in in the browser under way: its number and how to stop it.
  String? _code;
  SignInReturn? _waiting;

  @override
  void initState() {
    super.initState();
    unawaited(_restore());
  }

  Future<void> _restore() async {
    final config = await _store.load();
    if (!mounted) return;
    setState(() {
      _address.text = config.origin?.toString() ?? '';
      if (config.signIn case PasswordSignIn(:final user)) _user.text = user;
    });
    if (config.origin != null) await _check();
  }

  @override
  void dispose() {
    unawaited(_waiting?.close());
    _address.dispose();
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  /// Stores the address and asks the server.
  Future<void> _check({RelaySignIn? signIn}) async {
    final origin = parseRelayOrigin(_address.text);
    if (origin == null) {
      setState(() {
        _result = null;
        _error = context.tr(
          'Das ist keine gültige Adresse. Sie muss mit https:// beginnen.',
        );
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final config = _store.value.value.withServer(origin, signIn: signIn);
    RelayProbe? result;
    String? error;
    try {
      result = await widget.probe(config.access!);
      await _store.save(config);
    } on Object {
      error = 'Die Zugangsdaten ließen sich auf diesem Gerät nicht speichern.';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _result = result;
      _error = error == null ? null : context.tr(error);
    });
  }

  Future<void> _signIn() async {
    final origin = parseRelayOrigin(_address.text);
    if (origin == null) return;
    final done = context.tr('Fertig. Du kannst zu Quizmo zurückkehren.');
    setState(() {
      _busy = true;
      _error = null;
    });
    SignInReturn? back;
    try {
      final request = await AppSignInRequest.create(origin);
      back = await SignInReturn.open(doneText: done, appLinks: widget.appLinks);
      if (!mounted) return;
      _waiting = back;
      setState(() => _code = request.code);
      final page = request.page(port: back.port);
      final opened =
          await (widget.openPage?.call(page) ??
              launchUrl(page, mode: LaunchMode.externalApplication));
      if (!opened) throw StateError('No browser');
      final data = await back.data.timeout(const Duration(minutes: 10));
      final session = await request.open(data);
      // The person may have stopped it or typed another address meanwhile.
      if (!mounted || _waiting != back) return;
      setState(() => _code = null);
      await _check(signIn: session);
    } on Object {
      if (!mounted || _waiting != back) return;
      setState(() {
        _busy = false;
        _code = null;
        _error = context.tr(
          'Die Anmeldung hat nicht geklappt. Versuch es noch einmal.',
        );
      });
    } finally {
      await back?.close();
      if (_waiting == back) _waiting = null;
    }
  }

  void _stopSignIn() {
    final waiting = _waiting;
    setState(() {
      _waiting = null;
      _code = null;
      _busy = false;
    });
    unawaited(waiting?.close());
  }

  Future<void> _remove() async {
    try {
      await _store.save(const InternetHostConfig());
    } on Object {
      // Gone for this run in any case.
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final message =
        _error ??
        switch (_result) {
          null => null,
          RelayProbe.ready => context.tr(
            'Alles bereit: Die App kann auf diesem Server Spiele öffnen.',
          ),
          final result => context.tr(relayProbeMessage(result)!),
        };
    final good = _error == null && _result == RelayProbe.ready;
    return AlertDialog(
      title: Text(context.tr('Eigener Quizmo-Server')),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                context.tr(
                  'Damit spielt ihr über das Internet: Die App öffnet den Raum auf deinem Server, alle anderen treten mit dem Einladungslink im Browser bei.',
                ),
              ),
              const SizedBox(height: QuizmoSpace.md),
              TextField(
                key: const ValueKey('internet-host-address'),
                controller: _address,
                enabled: _code == null,
                keyboardType: TextInputType.url,
                autocorrect: false,
                onChanged: (_) => setState(() {
                  _result = null;
                  _error = null;
                }),
                onSubmitted: (_) => _busy ? null : _check(),
                decoration: InputDecoration(
                  labelText: context.tr('Adresse des Servers'),
                  hintText: 'https://quiz.example.com',
                ),
              ),
              if (_result == RelayProbe.passwordNeeded) ...[
                const SizedBox(height: QuizmoSpace.sm),
                TextField(
                  key: const ValueKey('internet-host-user'),
                  controller: _user,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: context.tr('Benutzername'),
                  ),
                ),
                TextField(
                  key: const ValueKey('internet-host-password'),
                  controller: _password,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: context.tr('Passwort'),
                  ),
                ),
              ],
              const SizedBox(height: QuizmoSpace.md),
              if (_code case final code?) ...[
                Semantics(
                  liveRegion: true,
                  child: Text(
                    context.tr(
                      'Melde dich im Browser an und bestätige dort die Nummer {0}.',
                      [code],
                    ),
                    key: const ValueKey('internet-host-code'),
                  ),
                ),
                const SizedBox(height: QuizmoSpace.sm),
                OutlinedButton(
                  onPressed: _stopSignIn,
                  child: Text(context.tr('Anmeldung abbrechen')),
                ),
              ] else if (_result == RelayProbe.passwordNeeded)
                FilledButton(
                  key: const ValueKey('internet-host-password-sign-in'),
                  onPressed: _busy
                      ? null
                      : () => _check(
                          signIn: PasswordSignIn(
                            user: _user.text.trim(),
                            password: _password.text,
                          ),
                        ),
                  child: Text(context.tr('Anmelden')),
                )
              else if (_result == RelayProbe.signInNeeded)
                FilledButton.icon(
                  key: const ValueKey('internet-host-sign-in'),
                  onPressed: _busy ? null : _signIn,
                  icon: const Icon(Icons.open_in_new),
                  label: Text(context.tr('Im Browser anmelden')),
                )
              else
                OutlinedButton.icon(
                  key: const ValueKey('internet-host-check'),
                  onPressed: _busy ? null : _check,
                  icon: const Icon(Icons.network_check),
                  label: Text(context.tr(_busy ? 'Prüfe …' : 'Server prüfen')),
                ),
              if (message != null && _code == null) ...[
                const SizedBox(height: QuizmoSpace.md),
                Semantics(
                  liveRegion: true,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        good ? Icons.check_circle_outline : Icons.info_outline,
                        size: 20,
                      ),
                      const SizedBox(width: QuizmoSpace.sm),
                      Expanded(
                        child: Text(
                          message,
                          key: const ValueKey('internet-host-result'),
                          style: _error == null
                              ? null
                              : TextStyle(color: scheme.error),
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
        if (_store.value.value.origin != null)
          TextButton(
            key: const ValueKey('internet-host-remove'),
            onPressed: _remove,
            child: Text(context.tr('Server entfernen')),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.tr('Schließen')),
        ),
      ],
    );
  }
}
