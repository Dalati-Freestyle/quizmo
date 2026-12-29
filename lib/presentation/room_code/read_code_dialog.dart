/// Reads a room code or TV code (#228) out of a pasted, chosen or dropped
/// picture, or from its text. Everything happens on this device.
library;

import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/crypto/session_code.dart';
import '../common/clipboard_picture.dart';
import '../common/qr_picture.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';

/// Lets somebody choose a picture; replaced in tests.
@visibleForTesting
Future<Uint8List?> Function() pickCodePicture = () async =>
    (await FilePicker.pickFile(type: FileType.image))?.readAsBytes();

/// Reads the picture in the clipboard; replaced in tests.
@visibleForTesting
Future<Uint8List?> Function() pasteCodePicture = readClipboardPicture;

/// Asks for a code of the kind [T]. [check] says what is wrong with one that
/// was read (a German key), or `null` when it fits. Returns `null` when
/// closed.
Future<T?> showReadCodeDialog<T extends SessionCode>(
  BuildContext context, {
  required String title,
  required String explanation,
  String? Function(T code)? check,
}) => showDialog<T>(
  context: context,
  builder: (_) =>
      _ReadCodeDialog<T>(title: title, explanation: explanation, check: check),
);

class _ReadCodeDialog<T extends SessionCode> extends StatefulWidget {
  const _ReadCodeDialog({
    required this.title,
    required this.explanation,
    this.check,
  });

  final String title;
  final String explanation;
  final String? Function(T code)? check;

  @override
  State<_ReadCodeDialog<T>> createState() => _ReadCodeDialogState<T>();
}

class _ReadCodeDialogState<T extends SessionCode>
    extends State<_ReadCodeDialog<T>> {
  final _text = TextEditingController();
  String? _problem;
  bool _busy = false;
  late final void Function() _stopListening;

  @override
  void initState() {
    super.initState();
    _stopListening = listenForPastes(
      onPicture: (picture) => unawaited(_read(() async => picture)),
      onText: (text) {
        // Ordinary text goes into the field it was pasted into.
        if (_codeOf(text) != null) _take(text);
      },
    );
  }

  @override
  void dispose() {
    _stopListening();
    _text.dispose();
    super.dispose();
  }

  SessionCode? _codeOf(String text) {
    try {
      return SessionCode.tryParse(text);
    } on UnsupportedCodeException {
      return null;
    }
  }

  void _fail(String problem) => setState(() {
    _busy = false;
    _problem = problem;
  });

  /// Closes the dialog with the code in [text] or says what is wrong.
  void _take(String text) {
    if (!mounted) return;
    final SessionCode? code;
    try {
      code = SessionCode.tryParse(text);
    } on UnsupportedCodeException {
      _fail(
        'Dieser Code stammt aus einem neueren Quizmo. Aktualisiere Quizmo und versuch es noch einmal.',
      );
      return;
    }
    switch (code) {
      case final T code:
        if (widget.check?.call(code) case final problem?) {
          _fail(problem);
        } else {
          Navigator.of(context).pop(code);
        }
      case RoomCode():
        _fail(
          'Das ist ein Raum-Code. Hier wird der Code gebraucht, den der TV zeigt.',
        );
      case ScreenCode():
        _fail(
          'Das ist der Code eines TVs. Hier wird der Raum-Code gebraucht, den die Spielleitung zeigt.',
        );
      case null:
        _fail('Darin steht kein Code von Quizmo.');
    }
  }

  Future<void> _read(Future<Uint8List?> Function() source) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    Uint8List? picture;
    try {
      picture = await source();
    } on Object {
      if (mounted) _fail('Das Bild konnte nicht geöffnet werden.');
      return;
    }
    if (!mounted) return;
    if (picture == null) {
      setState(() => _busy = false);
      return;
    }
    final text = await readQrPicture(picture);
    if (!mounted) return;
    if (text == null) {
      _fail(
        'In diesem Bild ist kein QR-Code zu erkennen. Nimm einen Ausschnitt, auf dem der ganze Code scharf zu sehen ist.',
      );
      return;
    }
    _take(text);
  }

  /// „Einfügen“: a picture first, otherwise the code as text.
  Future<void> _paste() async {
    if (_busy) return;
    final picture = await pasteCodePicture();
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
        'In der Zwischenablage ist weder ein Bild noch ein Code. Wähle das Bild stattdessen aus.',
      );
      return;
    }
    _take(text);
  }

  /// The clipboard is the quick way on a PC, the gallery on a phone.
  bool get _pasteFirst => switch (defaultTargetPlatform) {
    TargetPlatform.android || TargetPlatform.iOS => false,
    _ => true,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final paste = (
      key: const ValueKey('read-code-paste'),
      icon: Icons.content_paste,
      label: context.tr('Einfügen'),
      action: _paste,
    );
    final choose = (
      key: const ValueKey('read-code-choose'),
      icon: Icons.image_outlined,
      label: context.tr('Bild auswählen'),
      action: () => _read(pickCodePicture),
    );
    final (first, second) = _pasteFirst ? (paste, choose) : (choose, paste);
    final dialog = AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(widget.explanation),
              const SizedBox(height: QuizmoSpace.sm),
              Text(
                context.tr(
                  _pasteFirst
                      ? 'Mach einen Screenshot vom QR-Code und füge ihn hier mit Strg+V ein, oder wähle eine Bilddatei. Das Bild bleibt auf diesem Gerät.'
                      : 'Wähle den Screenshot des QR-Codes aus oder nimm dabei ein Foto auf. Das Bild bleibt auf diesem Gerät.',
                ),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: QuizmoSpace.lg),
              FilledButton.icon(
                key: first.key,
                autofocus: true,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: _busy ? null : () => unawaited(first.action()),
                icon: Icon(first.icon),
                label: Text(first.label),
              ),
              const SizedBox(height: QuizmoSpace.sm),
              OutlinedButton.icon(
                key: second.key,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: _busy ? null : () => unawaited(second.action()),
                icon: Icon(second.icon),
                label: Text(second.label),
              ),
              const SizedBox(height: QuizmoSpace.lg),
              TextField(
                key: const ValueKey('read-code-text'),
                controller: _text,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: context.tr('Oder den Code als Text'),
                  suffixIcon: IconButton(
                    tooltip: context.tr('Code übernehmen'),
                    icon: const Icon(Icons.check),
                    onPressed: () => _take(_text.text),
                  ),
                ),
                onSubmitted: _take,
              ),
              if (_busy) ...[
                const SizedBox(height: QuizmoSpace.md),
                Text(context.tr('Das Bild wird gelesen …')),
                const SizedBox(height: QuizmoSpace.xs),
                const LinearProgressIndicator(),
              ],
              if (_problem case final problem?) ...[
                const SizedBox(height: QuizmoSpace.md),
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
                          key: const ValueKey('read-code-problem'),
                          style: TextStyle(color: scheme.error),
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
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.tr('Cancel')),
        ),
      ],
    );
    // Browsers hand over what was pasted themselves (`listenForPastes`).
    if (kIsWeb) return dialog;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyV, control: true): () =>
            unawaited(_paste()),
        const SingleActivator(LogicalKeyboardKey.keyV, meta: true): () =>
            unawaited(_paste()),
      },
      child: dialog,
    );
  }
}
