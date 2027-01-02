/// Reads a room code or TV code (#228) with the live camera of a phone, out of
/// a pasted, chosen or dropped picture, or from its text. Everything happens on this device.
library;

import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/crypto/session_code.dart';
import '../../core/net/session_uri.dart';
import '../common/clipboard_picture.dart';
import '../common/paste_shortcut.dart';
import '../common/qr_picture.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import 'camera/camera_support.dart';
import 'scan_code_page.dart' deferred as scanner;

/// Lets somebody choose a picture; replaced in tests.
@visibleForTesting
Future<Uint8List?> Function() pickCodePicture = () async =>
    (await FilePicker.pickFile(type: FileType.image))?.readAsBytes();

/// Reads the picture in the clipboard; replaced in tests.
@visibleForTesting
Future<Uint8List?> Function() pasteCodePicture = readClipboardPicture;

/// Whether „Code scannen“ is offered; replaced in tests.
@visibleForTesting
bool Function() offersCodeScan = () => offersLiveCamera;

/// What a text turned out to be: the code, or what is wrong with it (a German
/// key). Neither: it is nothing of Quizmo.
typedef CodeReading<T> = ({T? code, String? problem});

/// Asks for a code of the kind [T]. [check] says what is wrong with one that
/// was read (a German key), or `null` when it fits. Returns `null` when
/// closed.
Future<T?> showReadCodeDialog<T extends SessionCode>(
  BuildContext context, {
  required String title,
  required String explanation,
  String? Function(T code)? check,
}) => showReadDialog<T>(
  context,
  title: title,
  explanation: explanation,
  read: (text) => switch (SessionCode.tryParse(text)) {
    final T code => switch (check?.call(code)) {
      final problem? => (code: null, problem: problem),
      null => (code: code, problem: null),
    },
    RoomCode() => (
      code: null,
      problem: 'Das ist ein Raum-Code. Hier wird der Code gebraucht, den der TV zeigt.',
    ),
    ScreenCode() => (
      code: null,
      problem: 'Das ist der Code eines TVs. Hier wird der Raum-Code gebraucht, den die Spielleitung zeigt.',
    ),
    null => (
      code: null,
      // Next to the room code stands the invitation, a QR code as well.
      problem: switch (Uri.tryParse(text.trim())) {
        final uri? when isInternetSession(uri) => 'Das ist der Einladungslink, nicht der Raum-Code. Nimm nur den QR-Code auf, über dem „Raum-Code“ steht.',
        _ => null,
      },
    ),
  },
);

/// Asks for a code that [read] understands. It may throw an
/// [UnsupportedCodeException]. Returns `null` when closed.
Future<T?> showReadDialog<T extends Object>(
  BuildContext context, {
  required String title,
  required String explanation,
  required CodeReading<T> Function(String text) read,
}) => showDialog<T>(
  context: context,
  builder: (_) =>
      _ReadCodeDialog<T>(title: title, explanation: explanation, read: read),
);

class _ReadCodeDialog<T extends Object> extends StatefulWidget {
  const _ReadCodeDialog({
    required this.title,
    required this.explanation,
    required this.read,
  });

  final String title;
  final String explanation;
  final CodeReading<T> Function(String text) read;

  @override
  State<_ReadCodeDialog<T>> createState() => _ReadCodeDialogState<T>();
}

class _ReadCodeDialogState<T extends Object> extends State<_ReadCodeDialog<T>> {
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
        if (_isCode(text)) _take(text);
      },
    );
  }

  @override
  void dispose() {
    _stopListening();
    _text.dispose();
    super.dispose();
  }

  bool _fits(String text) {
    try {
      return widget.read(text).code != null;
    } on UnsupportedCodeException {
      return false;
    }
  }

  bool _isCode(String text) {
    try {
      final (:code, :problem) = widget.read(text);
      return code != null || problem != null;
    } on UnsupportedCodeException {
      return true;
    }
  }

  /// Another code of Quizmo than the one asked for: no reason to search on. The
  /// link of the invitation is none, the room code stands next to it.
  bool _isWrongCode(String text) =>
      !text.startsWith(RegExp('https?://')) && _isCode(text);

  void _fail(String problem) => setState(() {
    _busy = false;
    _problem = problem;
  });

  /// Closes the dialog with the code in [text] or says what is wrong.
  void _take(String text) {
    if (!mounted) return;
    final CodeReading<T> reading;
    try {
      reading = widget.read(text);
    } on UnsupportedCodeException {
      _fail(_tooNew);
      return;
    }
    if (reading.code case final code?) {
      Navigator.of(context).pop(code);
    } else {
      _fail(reading.problem ?? 'Darin steht kein Code von Quizmo.');
    }
  }

  /// What the live camera does with a code it sees.
  ({bool fits, String? problem}) _judge(String text) {
    try {
      final (:code, :problem) = widget.read(text);
      return (fits: code != null, problem: problem);
    } on UnsupportedCodeException {
      return (fits: false, problem: _tooNew);
    }
  }

  static const _tooNew =
      'Dieser Code stammt aus einem neueren Quizmo. Aktualisiere Quizmo und versuch es noch einmal.';

  /// „Code scannen“: the camera, until it sees the code.
  Future<void> _scan() async {
    if (_busy) return;
    setState(() => _problem = null);
    final String? text;
    try {
      await scanner.loadLibrary();
      if (!mounted) return;
      text = await scanner.scanCode(
        context,
        title: widget.title,
        judge: _judge,
      );
    } on Object {
      // A browser without a connection cannot load the scanner.
      if (mounted) {
        _fail(
          'Der Scanner konnte nicht geladen werden. Wähle stattdessen ein Bild aus.',
        );
      }
      return;
    }
    if (text != null) _take(text);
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
    var texts = await readQrPictures(picture);
    if (!texts.any(_fits) && !texts.any(_isWrongCode)) {
      // A tilted photo of a screen, or the invitation was easier to read.
      texts = {
        ...texts,
        ...await readQrPictures(picture, thorough: true),
      }.toList();
    }
    if (!mounted) return;
    if (texts.isEmpty) {
      _fail(
        'In diesem Bild ist kein QR-Code zu erkennen. Nimm einen Ausschnitt, auf dem der ganze Code scharf zu sehen ist.',
      );
      return;
    }
    // The one asked for, whatever else is in the picture; otherwise one
    // that is at least a code and says what is wrong.
    _take(
      texts.where(_fits).firstOrNull ??
          texts.where(_isCode).firstOrNull ??
          texts.first,
    );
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
    final scan = (
      key: const ValueKey('read-code-scan'),
      icon: Icons.qr_code_scanner,
      label: context.tr('Code scannen'),
      action: _scan,
    );
    final scans = offersCodeScan();
    final ways = [
      if (scans) scan,
      if (_pasteFirst) ...[paste, choose] else ...[choose, paste],
    ];
    final first = ways.first;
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
                  scans
                      ? 'Halte die Kamera auf den QR-Code. Du kannst auch ein Foto oder einen Screenshot davon auswählen. Alles bleibt auf diesem Gerät.'
                      : _pasteFirst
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
              for (final way in ways.skip(1)) ...[
                const SizedBox(height: QuizmoSpace.sm),
                OutlinedButton.icon(
                  key: way.key,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                  onPressed: _busy ? null : () => unawaited(way.action()),
                  icon: Icon(way.icon),
                  label: Text(way.label),
                ),
              ],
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
    return PasteShortcut(onPaste: () => unawaited(_paste()), child: dialog);
  }
}
