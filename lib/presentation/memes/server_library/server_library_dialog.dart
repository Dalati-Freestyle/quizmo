/// Gives this device the key of the fixed meme sets on the own server (#228):
/// another device unlocks it, or it reads the key file or a picture of its QR
/// code. A device with the key file unlocks others.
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
import '../../../core/net/relay_access.dart';
import '../../common/clipboard_picture.dart';
import '../../common/paste_shortcut.dart';
import '../../common/qr_picture.dart';
import '../../common/quizmo_theme.dart';
import '../../l10n/app_localizations.dart';
import '../../settings/internet_host/internet_host_dialog.dart';
import '../meme_server_access.dart';
import 'device_unlock_dialogs.dart';
import 'library_key_store.dart';
import 'library_write_token.dart';
import 'server_library.dart';
import 'server_sets_page.dart';
import 'write_token_dialog.dart';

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
  RelayAccess? _server;

  /// Whether this device has a write token for [_server] (#260).
  bool _writes = false;
  bool _busy = true;
  String? _problem;
  List<MemeServerSetInfo> _sets = const [];

  /// The key as it was chosen while this dialog is open. A browser cannot
  /// read the one it stored, but unlocking others needs it.
  LibraryKey? _chosen;
  late final void Function() _stopListening;

  @override
  void initState() {
    super.initState();
    // Browsers hand over what was pasted themselves.
    _stopListening = listenForPastes(
      onPicture: (picture) {
        if (_onTop) unawaited(_read(() async => picture));
      },
      onText: (text) {
        if (_onTop) unawaited(_take(text));
      },
    );
    unawaited(_check());
  }

  @override
  void dispose() {
    _stopListening();
    super.dispose();
  }

  /// What is pasted into a dialog above this one belongs there.
  bool get _onTop => mounted && (ModalRoute.of(context)?.isCurrent ?? false);

  /// Reads what is set up here and asks the server for the sets.
  Future<void> _check() async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    final access = MemeServerAccess.instance;
    final server = await libraryServer();
    final key = await LibraryKeyStore.instance.load();
    final writes =
        server != null &&
        await LibraryWriteTokenStore.instance.load(server.origin) != null;
    final sets = await access.loadCatalog(refresh: true);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _server = server;
      _writes = writes;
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
    _chosen = key;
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
      // Without the key the token is of no use here.
      await LibraryWriteTokenStore.instance.delete();
      await LibraryKeyStore.instance.save(null);
    } on Object {
      if (mounted) {
        _fail('Der Schlüssel ließ sich auf diesem Gerät nicht entfernen.');
      }
      return;
    }
    _chosen = null;
    if (mounted) await _check();
  }

  /// Shows the code of this device until another one unlocked it.
  Future<void> _askForKey(RelayAccess server) async {
    if (await askForLibraryKey(context, server) && mounted) await _check();
  }

  /// Unlocks another device with the key of this one.
  Future<void> _unlockOther(RelayAccess server) async {
    final readable = switch (_key) {
      final key? when key.readable => key,
      _ => _chosen,
    };
    if (readable != null) {
      await unlockOtherDevice(context, server, readable);
      return;
    }
    // A browser: the key file is needed again. Taking it stores the same key.
    await _read(pickLibraryKeyFile);
    if (_chosen case final chosen? when mounted && _problem == null) {
      await unlockOtherDevice(context, server, chosen);
    }
  }

  /// Opens the sets for changes; asks for the write token when there is none.
  Future<void> _manage(RelayAccess server) async {
    if (!_writes) {
      final allowed = await askForWriteToken(
        context,
        check: (token) async {
          final writer = await openLibraryWriter(token: token);
          try {
            await writer!.space();
          } finally {
            writer?.close();
          }
          await LibraryWriteTokenStore.instance.save(server.origin, token);
        },
      );
      if (!allowed || !mounted) return;
      setState(() => _writes = true);
    }
    final writer = await openLibraryWriter();
    if (writer == null || !mounted) return;
    await openServerSets(context, writer);
    if (mounted) await _check();
  }

  /// Takes the write token off this device.
  Future<void> _stopWriting() async {
    try {
      await LibraryWriteTokenStore.instance.delete();
    } on Object {
      if (mounted) {
        _fail('Das Token ließ sich auf diesem Gerät nicht entfernen.');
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
    final server = _server;
    final hasServer = server != null;
    final unlocksOthers = LibraryKeyStore.instance.mayUnlockOthers;
    final templates = _sets.fold<int>(0, (sum, set) => sum + set.count);
    final (message, icon, color) = switch (_problem) {
      final problem? => (
        context.tr(problem),
        Icons.error_outline,
        scheme.error,
      ),
      null when _busy => (null, null, null),
      null when !hasServer => (
        context.tr(
          hasKey
              ? 'Der Schlüssel ist da. Richte noch deinen Quizmo-Server ein.'
              : 'Richte zuerst deinen Quizmo-Server ein.',
        ),
        Icons.info_outline,
        scheme.onSurface,
      ),
      null when !hasKey => (
        context.tr('Dieses Gerät ist noch nicht freigeschaltet.'),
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
    final dialog = AlertDialog(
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
                  'Auf deinem Server können Meme-Sets verschlüsselt liegen. Mit dem Schlüssel spielst du sie hier als Spielleitung, ohne sie zu importieren. Der Server selbst kann sie nicht lesen.',
                ),
              ),
              const SizedBox(height: QuizmoSpace.sm),
              Text(
                context.tr(
                  'Der Schlüssel entsteht beim Import der Sets: als Datei und als Bild mit QR-Code. Gib ihn nicht weiter. Wer ihn hat, schaltet andere Geräte einzeln frei.',
                ),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              if (kIsWeb) ...[
                const SizedBox(height: QuizmoSpace.sm),
                Text(
                  context.tr(
                    'Im Browser kommt Quizmo jedes Mal vom Server. Übernimmt jemand den Server, kann er die Sets hier abgreifen. In der installierten App geht das nicht.',
                  ),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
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
              if (!hasServer) ...[
                FilledButton.icon(
                  key: const ValueKey('server-library-server'),
                  onPressed: _busy ? null : () => unawaited(_setUpServer()),
                  icon: const Icon(Icons.public),
                  label: Text(context.tr('Server einrichten')),
                ),
                const SizedBox(height: QuizmoSpace.sm),
              ],
              if (hasServer && !hasKey) ...[
                FilledButton.icon(
                  key: const ValueKey('server-library-ask'),
                  onPressed: _busy ? null : () => unawaited(_askForKey(server)),
                  icon: const Icon(Icons.lock_open),
                  label: Text(context.tr('Dieses Gerät freischalten lassen')),
                ),
                const SizedBox(height: QuizmoSpace.sm),
              ],
              if (hasServer && hasKey && !kIsWeb) ...[
                FilledButton.icon(
                  key: const ValueKey('server-library-manage'),
                  onPressed: _busy ? null : () => unawaited(_manage(server)),
                  icon: const Icon(Icons.cloud_upload_outlined),
                  label: Text(context.tr('Sets verwalten')),
                ),
                const SizedBox(height: QuizmoSpace.sm),
              ],
              if (hasServer && unlocksOthers) ...[
                FilledButton.tonalIcon(
                  key: const ValueKey('server-library-unlock'),
                  onPressed: _busy
                      ? null
                      : () => unawaited(_unlockOther(server)),
                  icon: const Icon(Icons.phonelink_lock),
                  label: Text(context.tr('Anderes Gerät freischalten')),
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
              if (_writes) ...[
                const SizedBox(height: QuizmoSpace.sm),
                OutlinedButton.icon(
                  key: const ValueKey('server-library-stop-writing'),
                  onPressed: _busy ? null : () => unawaited(_stopWriting()),
                  icon: const Icon(Icons.edit_off_outlined),
                  label: Text(context.tr('Schreib-Token entfernen')),
                ),
              ],
              if (hasKey && hasServer) ...[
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
    );
    if (kIsWeb) return dialog;
    return PasteShortcut(onPaste: () => unawaited(_paste()), child: dialog);
  }
}
