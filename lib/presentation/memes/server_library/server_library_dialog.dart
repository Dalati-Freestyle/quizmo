/// Gives this app the key of the fixed meme sets on the own server (#228):
/// from the key file or a picture of its QR code, read on this device.
library;

import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/crypto/library_key.dart';
import '../../../core/crypto/session_code.dart' show UnsupportedCodeException;
import '../../../core/net/meme_server_store.dart';
import '../../common/clipboard_picture.dart';
import '../../common/paste_shortcut.dart';
import '../../common/qr_picture.dart';
import '../../common/quizmo_theme.dart';
import '../../l10n/app_localizations.dart';
import '../../settings/internet_host/internet_host_dialog.dart';
import '../../settings/internet_host/internet_host_store.dart';
import '../meme_server_access.dart';
import 'library_key_store.dart';

/// Lets somebody choose the key file or a picture; replaced in tests.
@visibleForTesting
Future<Uint8List?> Function() pickLibraryKeyFile = () async =>
    (await FilePicker.pickFile())?.readAsBytes();

/// Reads the picture in the clipboard; replaced in tests.
@visibleForTesting
Future<Uint8List?> Function() pasteLibraryKeyPicture = readClipboardPicture;

/// Opens the settings of the fixed sets.
Future<void> showServerLibraryDialog(BuildContext context) => showDialog<void>(
  context: context,
  builder: (_) => const _ServerLibraryDialog(),
);

class _ServerLibraryDialog extends StatefulWidget {
  const _ServerLibraryDialog();

  @override
  State<_ServerLibraryDialog> createState() => _ServerLibraryDialogState();
}

class _ServerLibraryDialogState extends State<_ServerLibraryDialog> {
  LibraryKey? _key;
  bool _hasServer = false;
  bool _busy = true;
  String? _problem;
  List<MemeServerSetInfo> _sets = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_check());
  }

  /// Reads what is set up here and asks the server for the sets.
  Future<void> _check() async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    final access = MemeServerAccess.instance;
    final server = (await InternetHostStore.instance.load()).origin;
    final key = await LibraryKeyStore.instance.load();
    final sets = await access.loadCatalog(refresh: true);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _hasServer = server != null;
      _key = key;
      _problem = access.problem.value;
      _sets = _problem == null ? sets : const [];
    });
  }

  void _fail(String problem) => setState(() {
    _busy = false;
    _problem = problem;
  });

  Future<void> _take(String text) async {
    final LibraryKey? key;
    try {
      key = LibraryKey.tryParse(text);
    } on UnsupportedCodeException {
      _fail(
        'Dieser Code stammt aus einem neueren Quizmo. Aktualisiere Quizmo und versuch es noch einmal.',
      );
      return;
    }
    if (key == null) {
      _fail('Darin steht kein Schlüssel für feste Meme-Sets.');
      return;
    }
    try {
      await LibraryKeyStore.instance.save(key);
    } on Object {
      if (mounted) {
        _fail('Der Schlüssel ließ sich auf diesem Gerät nicht speichern.');
      }
      return;
    }
    if (mounted) await _check();
  }

  Future<void> _read(Future<Uint8List?> Function() source) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    Uint8List? file;
    try {
      file = await source();
    } on Object {
      if (mounted) _fail('Die Datei konnte nicht geöffnet werden.');
      return;
    }
    if (!mounted) return;
    if (file == null) {
      setState(() => _busy = false);
      return;
    }
    // A key file is one short line; everything else should be a picture.
    final text = file.length < 1024
        ? utf8.decode(file, allowMalformed: true)
        : await readQrPicture(file);
    if (!mounted) return;
    if (text == null) {
      _fail(
        'Das ist weder eine Schlüsseldatei noch ein Bild mit lesbarem QR-Code.',
      );
      return;
    }
    await _take(text);
  }

  /// „Einfügen“: a picture first, otherwise the key as text.
  Future<void> _paste() async {
    if (_busy) return;
    final picture = await pasteLibraryKeyPicture();
    if (!mounted) return;
    if (picture != null) {
      await _read(() async => picture);
      return;
    }
    String? text;
    try {
      text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    } on Object {
      text = null;
    }
    if (!mounted) return;
    if (text == null || text.trim().isEmpty) {
      _fail(
        'In der Zwischenablage ist weder ein Bild noch ein Schlüssel. Wähle die Datei stattdessen aus.',
      );
      return;
    }
    await _take(text);
  }

  Future<void> _remove() async {
    try {
      await LibraryKeyStore.instance.save(null);
    } on Object {
      if (mounted) {
        _fail('Der Schlüssel ließ sich auf diesem Gerät nicht entfernen.');
      }
      return;
    }
    if (mounted) await _check();
  }

  Future<void> _setUpServer() async {
    await showInternetHostDialog(context);
    if (mounted) await _check();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final hasKey = _key != null;
    final templates = _sets.fold<int>(0, (sum, set) => sum + set.count);
    final (message, icon, color) = switch (_problem) {
      final problem? => (
        context.tr(problem),
        Icons.error_outline,
        scheme.error,
      ),
      null when _busy => (null, null, null),
      null when !_hasServer => (
        context.tr(
          hasKey
              ? 'Der Schlüssel ist da. Richte noch deinen Quizmo-Server ein.'
              : 'Richte zuerst deinen Quizmo-Server ein.',
        ),
        Icons.info_outline,
        scheme.onSurface,
      ),
      null when !hasKey => (
        context.tr('Diese App hat noch keinen Schlüssel.'),
        Icons.key_off_outlined,
        scheme.onSurface,
      ),
      null => (
        context.tr('Alles bereit. Sets: {0}, Vorlagen: {1}.', [
          _sets.length,
          templates,
        ]),
        Icons.check_circle_outline,
        scheme.onSurface,
      ),
    };
    return PasteShortcut(
      onPaste: () => unawaited(_paste()),
      child: AlertDialog(
        title: Text(context.tr('Feste Meme-Sets vom Server')),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  context.tr(
                    'Auf deinem Server können Meme-Sets verschlüsselt liegen. Mit dem Schlüssel spielt diese App sie als Spielleitung, ohne sie zu importieren. Der Server selbst kann sie nicht lesen.',
                  ),
                ),
                const SizedBox(height: QuizmoSpace.sm),
                Text(
                  context.tr(
                    'Der Schlüssel entsteht beim Import der Sets: als Datei und als Bild mit QR-Code. Er bleibt auf diesem Gerät. Gib ihn nur an Personen weiter, die alle Sets haben dürfen.',
                  ),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                if (_busy) ...[
                  const SizedBox(height: QuizmoSpace.md),
                  Text(context.tr('Prüfe …')),
                  const SizedBox(height: QuizmoSpace.xs),
                  const LinearProgressIndicator(),
                ],
                if (message != null) ...[
                  const SizedBox(height: QuizmoSpace.md),
                  Semantics(
                    liveRegion: true,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(icon, size: 20, color: color),
                        const SizedBox(width: QuizmoSpace.sm),
                        Expanded(
                          child: Text(
                            message,
                            key: const ValueKey('server-library-status'),
                            style: TextStyle(color: color),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: QuizmoSpace.lg),
                if (!_hasServer) ...[
                  FilledButton.icon(
                    key: const ValueKey('server-library-server'),
                    onPressed: _busy ? null : () => unawaited(_setUpServer()),
                    icon: const Icon(Icons.public),
                    label: Text(context.tr('Server einrichten')),
                  ),
                  const SizedBox(height: QuizmoSpace.sm),
                ],
                OutlinedButton.icon(
                  key: const ValueKey('server-library-choose'),
                  onPressed: _busy
                      ? null
                      : () => unawaited(_read(pickLibraryKeyFile)),
                  icon: const Icon(Icons.key_outlined),
                  label: Text(
                    context.tr(
                      hasKey
                          ? 'Anderen Schlüssel auswählen'
                          : 'Schlüsseldatei oder Bild auswählen',
                    ),
                  ),
                ),
                const SizedBox(height: QuizmoSpace.sm),
                OutlinedButton.icon(
                  key: const ValueKey('server-library-paste'),
                  onPressed: _busy ? null : () => unawaited(_paste()),
                  icon: const Icon(Icons.content_paste),
                  label: Text(context.tr('Einfügen')),
                ),
                if (hasKey && _hasServer) ...[
                  const SizedBox(height: QuizmoSpace.sm),
                  OutlinedButton.icon(
                    key: const ValueKey('server-library-check'),
                    onPressed: _busy ? null : () => unawaited(_check()),
                    icon: const Icon(Icons.refresh),
                    label: Text(context.tr('Erneut prüfen')),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          if (hasKey)
            TextButton(
              key: const ValueKey('server-library-remove'),
              onPressed: _busy ? null : () => unawaited(_remove()),
              child: Text(context.tr('Schlüssel entfernen')),
            ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(context.tr('Schließen')),
          ),
        ],
      ),
    );
  }
}
