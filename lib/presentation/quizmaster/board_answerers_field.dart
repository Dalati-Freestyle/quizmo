import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import 'editor/selection_dropdown.dart';
import '../l10n/app_localizations.dart';

/// Chooses who may answer the questions of a Jeopardy board: in the editor
/// for the quiz, on the host's board for the running game.
class BoardAnswerersField extends StatelessWidget {
  const BoardAnswerersField({
    required this.value,
    required this.onChanged,
    super.key,
  });

  final BoardAnswerers value;
  final ValueChanged<BoardAnswerers> onChanged;

  @override
  Widget build(BuildContext context) => SelectionDropdown<BoardAnswerers>(
    key: const ValueKey('board-answerers'),
    label: context.tr("Wer darf antworten?"),
    value: value,
    items: [
      for (final answerers in BoardAnswerers.values)
        DropdownMenuItem(
          value: answerers,
          child: Text(switch (answerers) {
            BoardAnswerers.pickingTeam => context.tr("Nur das Team am Zug"),
            BoardAnswerers.buzzerForAll => context.tr(
              "Alle, aber nur bei Buzzer-Fragen",
            ),
            BoardAnswerers.everybody => context.tr("Alle, bei jeder Frage"),
          }),
        ),
    ],
    onChanged: (value) {
      if (value != null) onChanged(value);
    },
  );
}
