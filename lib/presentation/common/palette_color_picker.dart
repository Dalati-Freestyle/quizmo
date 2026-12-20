/// Swatches of the shared named palette ([TeamColor]).
library;

import 'package:material_ui/material_ui.dart';

import '../../core/models/team_color.dart';
import '../l10n/app_localizations.dart';
import 'quizmo_theme.dart';

/// Lets the user pick one palette colour by tapping its swatch.
///
/// Every swatch carries the colour's name as tooltip and semantics label, so
/// the colour is never the only cue.
class PaletteColorPicker extends StatelessWidget {
  /// Creates the picker.
  const PaletteColorPicker({
    required this.selected,
    required this.onSelected,
    this.keyPrefix = 'palette',
    super.key,
  });

  /// The current colour, marked with a check.
  final TeamColor? selected;

  /// Receives the tapped colour.
  final ValueChanged<TeamColor> onSelected;

  /// Prefix of the swatch keys (`<prefix>-<index>`).
  final String keyPrefix;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: QuizmoSpace.sm,
    runSpacing: QuizmoSpace.sm,
    children: [
      for (final color in TeamColor.values)
        Tooltip(
          message: context.tr(color.labelKey),
          child: Semantics(
            button: true,
            selected: color == selected,
            label: context.tr(color.labelKey),
            child: InkWell(
              key: ValueKey('$keyPrefix-${color.index}'),
              customBorder: const CircleBorder(),
              onTap: () => onSelected(color),
              // 44 px to touch; the chosen swatch gets a ring and a tick in
              // black or white, whichever reads on the colour.
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    width: 2,
                    color: color == selected
                        ? Theme.of(context).colorScheme.onSurface
                        : Colors.transparent,
                  ),
                ),
                padding: const EdgeInsets.all(3),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: paintedTeamColor(context, color.argb),
                  ),
                  child: color == selected
                      ? Icon(
                          Icons.check,
                          size: 20,
                          color:
                              paintedTeamColor(
                                    context,
                                    color.argb,
                                  ).computeLuminance() >
                                  0.4
                              ? Colors.black
                              : Colors.white,
                        )
                      : null,
                ),
              ),
            ),
          ),
        ),
    ],
  );
}
