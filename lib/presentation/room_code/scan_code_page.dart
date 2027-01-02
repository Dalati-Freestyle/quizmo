/// Reads a code with the live camera (#228). Loaded only when somebody scans.
/// No picture is kept, sent or logged.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../common/qr_frame.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import 'camera/live_camera.dart';

/// What to do with the text of a scanned code: take it, or go on and say what
/// is wrong with it (a German key; `null` for a code that is not of Quizmo).
typedef ScannedCode = ({bool fits, String? problem});

/// Opens the camera; replaced in tests.
@visibleForTesting
Future<LiveCamera> Function() openScanCamera = openLiveCamera;

/// Scans until [judge] takes a code and returns its text, `null` when closed.
/// Other codes never end the scan: the invitation stands next to the room
/// code.
Future<String?> scanCode(
  BuildContext context, {
  required String title,
  required ScannedCode Function(String text) judge,
}) => Navigator.of(context).push<String>(
  MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => _ScanCodePage(title: title, judge: judge),
  ),
);

class _ScanCodePage extends StatefulWidget {
  const _ScanCodePage({required this.title, required this.judge});

  final String title;
  final ScannedCode Function(String text) judge;

  @override
  State<_ScanCodePage> createState() => _ScanCodePageState();
}

class _ScanCodePageState extends State<_ScanCodePage> {
  /// Between two looks, so that the page stays smooth.
  static const _pause = Duration(milliseconds: 120);

  late final AppLifecycleListener _lifecycle;
  LiveCamera? _camera;
  CameraProblem? _trouble;
  String? _problem;

  /// Counts the attempts: whatever belongs to an older one is over.
  int _attempt = 0;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      // Nobody looks: the camera belongs to others. The question for the
      // permission does not hide the app.
      onHide: _stop,
      onShow: () {
        if (_trouble == null) unawaited(_start());
      },
    );
    unawaited(_start());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _attempt++;
    _release(_camera);
    super.dispose();
  }

  static void _release(LiveCamera? camera) {
    if (camera != null) unawaited(camera.close().catchError((Object _) {}));
  }

  void _stop() {
    _attempt++;
    _release(_camera);
    if (mounted) setState(() => _camera = null);
  }

  Future<void> _start() async {
    final attempt = ++_attempt;
    _release(_camera);
    setState(() {
      _camera = null;
      _trouble = null;
    });
    final LiveCamera camera;
    try {
      camera = await openScanCamera();
    } on Object catch (error) {
      if (mounted && attempt == _attempt) {
        setState(
          () => _trouble = error is CameraProblemException
              ? error.problem
              : CameraProblem.failed,
        );
      }
      return;
    }
    if (!mounted || attempt != _attempt) {
      _release(camera);
      return;
    }
    setState(() => _camera = camera);
    while (mounted && attempt == _attempt) {
      List<String> texts;
      try {
        final frame = await camera.grab();
        texts = frame == null ? const [] : await compute(decodeQrFrame, frame);
      } on Object {
        // One unreadable picture; the next one follows.
        texts = const [];
      }
      if (!mounted || attempt != _attempt) return;
      if (_take(texts)) return;
      await Future<void>.delayed(_pause);
    }
  }

  /// Closes the page with the code asked for, wherever it stands in [texts].
  bool _take(List<String> texts) {
    String? problem;
    for (final text in texts) {
      final code = widget.judge(text);
      if (code.fits) {
        _attempt++;
        Navigator.of(context).pop(text);
        return true;
      }
      problem ??= code.problem;
    }
    if (problem != null && problem != _problem) {
      setState(() => _problem = problem);
    }
    return false;
  }

  static String _textOf(CameraProblem trouble) => switch (trouble) {
    CameraProblem.refused => 'Quizmo darf die Kamera nicht benutzen. Erlaube sie in den Einstellungen deines Geräts oder Browsers, oder geh zurück und wähle ein Bild vom QR-Code aus.',
    CameraProblem.missing => 'Auf diesem Gerät ist keine Kamera zu finden. Geh zurück und wähle ein Bild vom QR-Code aus.',
    CameraProblem.failed => 'Die Kamera lässt sich nicht öffnen. Vielleicht benutzt sie gerade eine andere App. Du kannst auch zurückgehen und ein Bild vom QR-Code auswählen.',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final trouble = _trouble;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: trouble != null
                  ? Center(
                      child: ExcludeSemantics(
                        child: Icon(
                          Icons.no_photography_outlined,
                          size: 72,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  : switch (_camera) {
                      final camera? => Semantics(
                        label: context.tr('Bild der Kamera'),
                        image: true,
                        child: ExcludeSemantics(
                          key: const ValueKey('scan-preview'),
                          child: camera.buildPreview(context),
                        ),
                      ),
                      null => const Center(child: CircularProgressIndicator()),
                    },
            ),
            // Below the picture, never on it: in a browser the video would
            // swallow the taps.
            Padding(
              padding: const EdgeInsets.all(QuizmoSpace.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      context.tr(
                        trouble != null ? _textOf(trouble) : _problem ?? 'Halte die Kamera auf den QR-Code, bis Quizmo ihn erkennt. Das Bild bleibt auf diesem Gerät.',
                      ),
                      key: const ValueKey('scan-message'),
                      style: theme.textTheme.bodyLarge,
                    ),
                  ),
                  const SizedBox(height: QuizmoSpace.md),
                  if (trouble != null) ...[
                    FilledButton.icon(
                      key: const ValueKey('scan-retry'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                      ),
                      onPressed: () => unawaited(_start()),
                      icon: const Icon(Icons.photo_camera_outlined),
                      label: Text(context.tr('Noch einmal versuchen')),
                    ),
                    const SizedBox(height: QuizmoSpace.sm),
                  ],
                  OutlinedButton(
                    key: const ValueKey('scan-back'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(context.tr('Anderen Weg wählen')),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
