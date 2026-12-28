/// A short text field whose value applies when the user is done typing.
library;

import 'package:material_ui/material_ui.dart';

/// Applies its text with enter **or** when the field is left, never for the
/// first digit of a longer number. A text that [onCommit] refuses is taken
/// back when the field is left: what stands there is always in force.
///
/// Give it a key that contains [initialValue], so that it follows a value
/// changed elsewhere.
class CommitField extends StatefulWidget {
  /// Creates the field.
  const CommitField({
    required this.initialValue,
    required this.decoration,
    required this.onCommit,
    this.keyboardType = TextInputType.number,
    super.key,
  });

  /// The value in force.
  final String initialValue;

  /// Label, suffix and so on.
  final InputDecoration decoration;

  /// Applies the text; `false` when it is no valid value.
  final bool Function(String text) onCommit;

  /// The keyboard to show.
  final TextInputType keyboardType;

  @override
  State<CommitField> createState() => _CommitFieldState();
}

class _CommitFieldState extends State<CommitField> {
  late final _text = TextEditingController(text: widget.initialValue);
  final _focus = FocusNode();

  /// The text applied last, so leaving the field after enter does nothing.
  late String _applied = widget.initialValue;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _commit();
    });
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _commit() {
    final text = _text.text.trim();
    if (text == _applied) return;
    if (widget.onCommit(text)) {
      _applied = text;
    } else {
      _text.text = _applied;
    }
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _text,
    focusNode: _focus,
    keyboardType: widget.keyboardType,
    decoration: widget.decoration,
    onSubmitted: (_) => _commit(),
    onTapOutside: (_) => _focus.unfocus(),
  );
}
