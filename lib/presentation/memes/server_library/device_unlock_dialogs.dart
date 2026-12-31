/// Unlocking one device for the fixed meme sets (#228): the new device shows
/// its code, a device with the key file reads it and sends the key.
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/crypto/device_code.dart';
import '../../../core/crypto/library_key.dart';
import '../../../core/net/device_unlock.dart';
import '../../../core/net/meme_server_store.dart';
import '../../../core/net/relay_access.dart';
import '../../../core/net/sealed_meme_store.dart';
import '../../../core/net/sealed_waiter.dart';
import '../../common/quizmo_theme.dart';
import '../../l10n/app_localizations.dart';
import '../../room_code/code_picture.dart';
import '../../room_code/read_code_dialog.dart';
import 'library_key_store.dart';

/// Shows the code of this device and waits until somebody unlocked it over
/// the server of [access]. Whether this device has the key now.
Future<bool> askForLibraryKey(BuildContext context, RelayAccess access) async =>
    await showDialog<bool>(
      context: context,
      // A tap beside it must not throw the code away.
      barrierDismissible: false,
      builder: (_) => _DeviceCodeDialog(access: access),
    ) ??
    false;

/// Reads the code of another device and sends it [key] over the server of
/// [access].
Future<void> unlockOtherDevice(
  BuildContext context,
  RelayAccess access,
  LibraryKey key,
) async {
  final code = await showReadDialog<DeviceCode>(
    context,
    title: context.tr('Anderes Gerät freischalten'),
    explanation: context.tr(
      'Auf dem anderen Gerät unter „Feste Meme-Sets vom Server“ auf „Dieses Gerät freischalten lassen“ tippen. Es zeigt dann einen QR-Code: Lass ihn dir als Bild schicken.',
    ),
    read: (text) => switch (DeviceCode.tryParse(text)) {
      null => (code: null, problem: null),
      final code when code.server.origin != access.origin.origin => (
        code: null,
        problem: 'Das andere Gerät nutzt einen anderen Quizmo-Server. Dort muss dieselbe Adresse eingetragen sein wie hier.',
      ),
      final code => (code: code, problem: null),
    },
  );
  if (code == null || !context.mounted) return;
  await showDialog<void>(
    context: context,
    // A tap beside it must not throw a typed number away.
    barrierDismissible: false,
    builder: (_) => _ConfirmDevice(code: code, access: access, libraryKey: key),
  );
}

/// Keeps a typed number in groups of three, the cursor behind the same digit.
class _NumberFormatter extends TextInputFormatter {
  const _NumberFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final all = DeviceCode.digitsOf(newValue.text);
    final digits = all.length <= DeviceCode.numberLength
        ? all
        : all.substring(0, DeviceCode.numberLength);
    final cursor = newValue.selection.extentOffset;
    final before = cursor < 0
        ? digits
        : DeviceCode.digitsOf(newValue.text.substring(0, cursor));
    final text = DeviceCode.groupDigits(digits);
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(
        offset: DeviceCode.groupDigits(before).length.clamp(0, text.length),
      ),
    );
  }
}

class _DeviceCodeDialog extends StatefulWidget {
  const _DeviceCodeDialog({required this.access});

  final RelayAccess access;

  @override
  State<_DeviceCodeDialog> createState() => _DeviceCodeDialogState();
}

class _DeviceCodeDialogState extends State<_DeviceCodeDialog> {
  DeviceUnlockRequest? _request;
  SealedWaiter<LibraryKey>? _waiter;
  DateTime _end = DateTime.now();
  Timer? _expiry;
  bool _waiting = false;
  String? _problem;

  /// The number of the code. It stands apart from the picture: a screenshot
  /// of the code must not carry the number that is to protect it.
  String? _number;
  bool _showNumber = false;

  /// Somebody sent a key that opens nothing on this server.
  bool _refused = false;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  void _stop() {
    _expiry?.cancel();
    _waiter?.close();
    _waiter = null;
    _request = null;
  }

  void _fail(String problem) => setState(() {
    _stop();
    _problem = problem;
  });

  /// Makes a new code and waits with it.
  Future<void> _start() async {
    setState(() {
      _stop();
      _problem = null;
      _waiting = false;
      _number = null;
      _showNumber = false;
      _refused = false;
    });
    final probe = await probeRelay(widget.access);
    if (!mounted) return;
    switch (probe) {
      case RelayProbe.ready:
        break;
      case RelayProbe.signInNeeded || RelayProbe.passwordNeeded:
        _fail(
          'Der Server verlangt eine Anmeldung. Melde dich zuerst in den Einstellungen unter „Eigener Quizmo-Server“ an.',
        );
        return;
      case RelayProbe.tooOld || RelayProbe.notQuizmo || RelayProbe.unreachable:
        _fail(
          kIsWeb
              ? 'Der Server antwortet nicht. Lade die Seite neu und melde dich an, falls er danach fragt.'
              : 'Der Server ist nicht erreichbar.',
        );
        return;
    }
    final request = await DeviceUnlockRequest.create(
      widget.access.origin,
      inBrowser: kIsWeb,
    );
    if (!mounted) return;
    setState(() {
      _request = request;
      _end = DateTime.now().add(DeviceCode.validity);
      _expiry = Timer(DeviceCode.validity, _expire);
      _waiter = request.wait(
        access: widget.access,
        onKey: (key) => unawaited(_take(key)),
        accepts: _fits,
        onWaiting: (waiting) {
          if (mounted) setState(() => _waiting = waiting);
        },
      );
    });
    final number = await request.code.checkNumber();
    if (mounted && identical(_request, request)) {
      setState(() => _number = number);
    }
  }

  /// Whether [key] belongs to the sets of this server. Whoever saw the code
  /// can send any key; only the right one finds something here.
  Future<bool> _fits(LibraryKey key) async {
    final store = SealedMemeStore(access: widget.access, key: key);
    try {
      await store.catalog();
    } on MemeServerException catch (error) {
      if (error.statusCode == 404) {
        if (mounted) setState(() => _refused = true);
        return false;
      }
      // Not reachable right now or something newer: no sign of a wrong key.
    } finally {
      store.close();
    }
    return true;
  }

  void _expire() {
    if (mounted) _fail('Der Code ist abgelaufen.');
  }

  Future<void> _take(LibraryKey key) async {
    if (!mounted) return;
    // Timers stand still while a phone sleeps.
    if (DateTime.now().isAfter(_end)) {
      _expire();
      return;
    }
    try {
      await LibraryKeyStore.instance.save(key, received: true);
    } on Object {
      if (mounted) {
        _fail('Der Schlüssel ließ sich auf diesem Gerät nicht speichern.');
      }
      return;
    }
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final request = _request;
    return AlertDialog(
      title: Text(context.tr('Dieses Gerät freischalten lassen')),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (request != null && _showNumber) ...[
                Text(
                  context.tr(
                    'Hat die andere Person den Code eingelesen? Dann lies ihr diese Nummer vor, am Telefon oder persönlich. Schick sie nicht im selben Chat wie den Code.',
                  ),
                ),
                const SizedBox(height: QuizmoSpace.lg),
                Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      _number!,
                      key: const ValueKey('device-check-number'),
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: QuizmoSpace.lg),
                OutlinedButton.icon(
                  key: const ValueKey('device-show-code'),
                  onPressed: () => setState(() => _showNumber = false),
                  icon: const Icon(Icons.qr_code),
                  label: Text(context.tr('Code zeigen')),
                ),
                const SizedBox(height: QuizmoSpace.md),
              ] else if (request != null) ...[
                Text(
                  context.tr(
                    'Schick dieses Bild der Person, die den Schlüssel hat. Sie liest es in ihrer Quizmo-App ein. Der Code gilt nur für dieses Gerät und 10 Minuten lang. Lass Quizmo so lange offen.',
                  ),
                ),
                const SizedBox(height: QuizmoSpace.md),
                Center(
                  child: CodePicture(
                    request.code.text,
                    label: context.tr('QR-Code dieses Geräts'),
                  ),
                ),
                const SizedBox(height: QuizmoSpace.md),
                CodePassingButtons(
                  request.code.text,
                  fileName: 'quizmo-geraete-code.png',
                  keyPrefix: 'device-code',
                  copied: 'Code als Bild kopiert.',
                  copiedText: 'Code als Text kopiert.',
                  saved: 'Code gespeichert.',
                  notSaved: 'Der Code wurde nicht gespeichert.',
                ),
                const SizedBox(height: QuizmoSpace.md),
                Text(
                  context.tr(
                    'Danach fragt die andere Person nach einer Nummer. Erst damit wird dieses Gerät freigeschaltet.',
                  ),
                ),
                const SizedBox(height: QuizmoSpace.sm),
                FilledButton.tonalIcon(
                  key: const ValueKey('device-show-number'),
                  onPressed: _number == null
                      ? null
                      : () => setState(() => _showNumber = true),
                  icon: const Icon(Icons.pin_outlined),
                  label: Text(context.tr('Nummer zeigen')),
                ),
                const SizedBox(height: QuizmoSpace.md),
              ],
              if (_problem case final problem?) ...[
                Semantics(
                  liveRegion: true,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.error_outline, size: 20, color: scheme.error),
                      const SizedBox(width: QuizmoSpace.sm),
                      Expanded(
                        child: Text(
                          context.tr(problem),
                          key: const ValueKey('device-code-problem'),
                          style: TextStyle(color: scheme.error),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: QuizmoSpace.md),
                OutlinedButton.icon(
                  key: const ValueKey('device-code-again'),
                  onPressed: () => unawaited(_start()),
                  icon: const Icon(Icons.refresh),
                  label: Text(context.tr('Neuen Code zeigen')),
                ),
              ] else ...[
                if (_refused) ...[
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      context.tr(
                        'Es kam ein Schlüssel an, der nicht zu diesem Server passt. Dieses Gerät wartet weiter.',
                      ),
                      key: const ValueKey('device-code-refused'),
                      style: TextStyle(color: scheme.error),
                    ),
                  ),
                  const SizedBox(height: QuizmoSpace.sm),
                ],
                Text(
                  context.tr(
                    request == null
                        ? 'Prüfe …'
                        : _waiting
                        ? 'Wartet auf die Freischaltung …'
                        : 'Verbinde mit dem Server …',
                  ),
                  key: const ValueKey('device-code-status'),
                ),
                const SizedBox(height: QuizmoSpace.xs),
                const LinearProgressIndicator(),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(context.tr('Cancel')),
        ),
      ],
    );
  }
}

class _ConfirmDevice extends StatefulWidget {
  const _ConfirmDevice({
    required this.code,
    required this.access,
    required this.libraryKey,
  });

  final DeviceCode code;
  final RelayAccess access;
  final LibraryKey libraryKey;

  @override
  State<_ConfirmDevice> createState() => _ConfirmDeviceState();
}

class _ConfirmDeviceState extends State<_ConfirmDevice> {
  bool _busy = false;
  DeviceUnlockResult? _result;
  final _field = TextEditingController();

  /// What the other device has to show if nobody swapped the code. It stands
  /// nowhere here, so nobody can confirm without asking for the other one.
  late final Future<String> _number = widget.code.checkNumber();

  /// Whether the typed number is right; `null` until it is complete.
  bool? _matches;

  @override
  void initState() {
    super.initState();
    unawaited(_number);
  }

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  Future<void> _compare(String text) async {
    final typed = DeviceCode.digitsOf(text);
    if (_matches != null) setState(() => _matches = null);
    if (typed.length != DeviceCode.numberLength) return;
    final number = DeviceCode.digitsOf(await _number);
    // Changed while it was worked out.
    if (!mounted || DeviceCode.digitsOf(_field.text) != typed) return;
    setState(() => _matches = typed == number);
  }

  Future<void> _send() async {
    if (_busy || _matches != true) return;
    setState(() {
      _busy = true;
      _result = null;
    });
    final result = await sendLibraryKey(
      widget.code,
      widget.libraryKey,
      access: widget.access,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _result = result;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sent = _result == DeviceUnlockResult.sent;
    final problem = switch (_result) {
      null || DeviceUnlockResult.sent => null,
      DeviceUnlockResult.gone => 'Das andere Gerät wartet nicht mehr. Lass dir den Code schicken, den es jetzt zeigt.',
      DeviceUnlockResult.signInNeeded => 'Der Server verlangt eine Anmeldung. Melde dich zuerst in den Einstellungen unter „Eigener Quizmo-Server“ an.',
      DeviceUnlockResult.failed =>
        'Der Server ist nicht erreichbar. Versuch es noch einmal.',
    };
    return AlertDialog(
      title: Text(
        context.tr(sent ? 'Schlüssel gesendet' : 'Dieses Gerät freischalten?'),
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (sent)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.check_circle,
                      color: QuizmoColors.of(context).success,
                    ),
                    const SizedBox(width: QuizmoSpace.sm),
                    Expanded(
                      child: Text(
                        context.tr(
                          'Das andere Gerät zeigt gleich, dass es bereit ist. Wartet es weiter, lass dir einen neuen Code schicken.',
                        ),
                        key: const ValueKey('device-unlocked'),
                      ),
                    ),
                  ],
                )
              else ...[
                Text(
                  context.tr(
                    'Lass dir die Nummer vorlesen, die das andere Gerät unter „Nummer zeigen“ anzeigt, am Telefon oder persönlich, und tipp sie hier ein. So fällt auf, wenn jemand den Code ausgetauscht hat.',
                  ),
                ),
                const SizedBox(height: QuizmoSpace.lg),
                TextField(
                  key: const ValueKey('device-number-field'),
                  controller: _field,
                  autofocus: true,
                  enabled: !_busy,
                  keyboardType: TextInputType.number,
                  autocorrect: false,
                  enableSuggestions: false,
                  inputFormatters: const [_NumberFormatter()],
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                  decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    labelText: context.tr('Nummer des anderen Geräts'),
                    helperText: _matches ?? false
                        ? context.tr('Die Nummer passt.')
                        : context.tr('15 Ziffern'),
                  ),
                  onChanged: (text) => unawaited(_compare(text)),
                  onSubmitted: (_) => unawaited(_send()),
                ),
                if (_matches == false) ...[
                  const SizedBox(height: QuizmoSpace.sm),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      context.tr(
                        'Die Nummer passt nicht zu diesem Code. Hast du dich nicht vertippt, hat jemand den Code ausgetauscht: Dann brich ab.',
                      ),
                      key: const ValueKey('device-number-wrong'),
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                ],
                const SizedBox(height: QuizmoSpace.lg),
                Text(
                  context.tr(
                    'Das Gerät kann danach alle festen Meme-Sets dieses Servers spielen, aber keine weiteren Geräte freischalten. Zurücknehmen kannst du das nur, indem du die Sets mit einem neuen Schlüssel importierst.',
                  ),
                  style: theme.textTheme.bodySmall,
                ),
                if (widget.code.inBrowser) ...[
                  const SizedBox(height: QuizmoSpace.sm),
                  Text(
                    context.tr(
                      'Das ist ein Browser. Übernimmt jemand den Server, kann er die Sets dort abgreifen. Sicherer ist die installierte App.',
                    ),
                    key: const ValueKey('device-unlock-browser'),
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ],
              if (problem != null)
                Padding(
                  padding: const EdgeInsets.only(top: QuizmoSpace.md),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      context.tr(problem),
                      key: const ValueKey('device-unlock-problem'),
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        if (!sent)
          TextButton(
            // What is on its way cannot be called back.
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
            child: Text(context.tr('Cancel')),
          ),
        FilledButton(
          key: const ValueKey('device-unlock'),
          onPressed: _busy
              ? null
              : sent
              ? () => Navigator.of(context).pop()
              : _matches ?? false
              ? () => unawaited(_send())
              : null,
          child: Text(context.tr(sent ? 'Fertig' : 'Freischalten')),
        ),
      ],
    );
  }
}
