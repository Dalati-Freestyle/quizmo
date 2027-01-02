/// Asks for the write token of the own server (#260) and tries it out.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../core/net/meme_server_store.dart';
import '../../common/quizmo_theme.dart';
import '../../l10n/app_localizations.dart';

/// Lets somebody enter the token. [check] tries and stores it; a
/// [MemeServerException] says why it does not work. Returns whether this
/// device may write now.
Future<bool> askForWriteToken(
  BuildContext context, {
  required Future<void> Function(String token) check,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => _WriteTokenDialog(check: check),
    ) ??
    false;

class _WriteTokenDialog extends StatefulWidget {
  const _WriteTokenDialog({required this.check});
  final Future<void> Function(String token) check;

  @override
  State<_WriteTokenDialog> createState() => _WriteTokenDialogState();
}

class _WriteTokenDialogState extends State<_WriteTokenDialog> {
  final _token = TextEditingController();
  bool _busy = false;
  String? _problem;

  @override
  void dispose() {
    _token.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    final token = _token.text.trim();
    if (_busy || token.isEmpty) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    String? problem;
    try {
      // Nothing else fits into a header.
      if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(token)) {
        throw const MemeServerException('Das ist kein Schreib-Token.');
      }
      await widget.check(token);
    } on MemeServerException catch (error) {
      problem = error.message;
    } on Object {
      problem = 'Das Token ließ sich auf diesem Gerät nicht speichern.';
    }
    if (!mounted) return;
    if (problem == null) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _busy = false;
      _problem = problem;
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.tr('Sets auf dem Server ändern')),
    content: SizedBox(
      width: 460,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              context.tr(
                'Dafür braucht dieses Gerät ein Schreib-Token. Es steht in den Einstellungen deines Servers, am besten eines je Gerät.',
              ),
            ),
            const SizedBox(height: QuizmoSpace.lg),
            TextField(
              key: const ValueKey('write-token-field'),
              controller: _token,
              autofocus: true,
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: context.tr('Schreib-Token'),
                errorText: switch (_problem) {
                  final problem? => context.tr(problem),
                  null => null,
                },
                errorMaxLines: 4,
              ),
              onSubmitted: (_) => unawaited(_check()),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(false),
        child: Text(context.tr('Cancel')),
      ),
      FilledButton(
        key: const ValueKey('write-token-save'),
        style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
        onPressed: _busy ? null : () => unawaited(_check()),
        child: Text(context.tr(_busy ? 'Prüfe …' : 'Prüfen und speichern')),
      ),
    ],
  );
}
