import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Calls [onPaste] on Ctrl+V (Cmd+V) in the dialog [child].
///
/// Keys only reach a dialog with the focus in it. A button that is disabled
/// while the dialog works loses it, so it is taken back here.
class PasteShortcut extends StatefulWidget {
  const PasteShortcut({required this.onPaste, required this.child, super.key});

  final VoidCallback onPaste;
  final Widget child;

  @override
  State<PasteShortcut> createState() => _PasteShortcutState();
}

class _PasteShortcutState extends State<PasteShortcut> {
  final _focus = FocusNode(skipTraversal: true, debugLabel: 'paste');

  @override
  void initState() {
    super.initState();
    _takeBack();
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _takeBack() => WidgetsBinding.instance.addPostFrameCallback((_) {
    // Not while another dialog is open above this one.
    if (mounted &&
        !_focus.hasFocus &&
        (ModalRoute.of(context)?.isCurrent ?? true)) {
      _focus.requestFocus();
    }
  });

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.keyV, control: true):
          widget.onPaste,
      const SingleActivator(LogicalKeyboardKey.keyV, meta: true):
          widget.onPaste,
    },
    child: Focus(
      focusNode: _focus,
      onFocusChange: (focused) {
        if (!focused) _takeBack();
      },
      child: widget.child,
    ),
  );
}
