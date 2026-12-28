/// Warning when only some questions have a slide for their category.
library;

import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import 'quizmo_theme.dart';

/// Some questions have a slide for their category, others do not: with
/// "category slide before every question" only some get one.
class CategorySlidesWarning extends StatelessWidget {
  const CategorySlidesWarning({
    required this.missing,
    required this.total,
    this.categories = const [],
    super.key,
  });

  /// Questions without a slide for their category.
  final int missing;

  /// All questions.
  final int total;

  /// Categories without a slide, when known.
  final List<String> categories;

  @override
  Widget build(BuildContext context) {
    // Attention, not an error: the quiz still runs.
    final colors = QuizmoColors.of(context);
    return Container(
      key: const ValueKey('category-slides-warning'),
      margin: const EdgeInsets.symmetric(vertical: QuizmoSpace.sm),
      padding: const EdgeInsets.all(QuizmoSpace.md),
      decoration: BoxDecoration(
        color: colors.warningContainer,
        borderRadius: BorderRadius.circular(QuizmoRadius.md),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_amber, color: colors.onWarningContainer),
          const SizedBox(width: QuizmoSpace.md),
          Expanded(
            child: Text(
              [
                context.tr(
                  '{0} von {1} Fragen haben keine Folie zu ihrer Kategorie. Sie starten ohne Kategorie-Folie.',
                  [missing, total],
                ),
                if (categories.isNotEmpty)
                  context.tr('Ohne Folie: {0}', [categories.join(', ')]),
              ].join(' '),
              style: TextStyle(color: colors.onWarningContainer),
            ),
          ),
        ],
      ),
    );
  }
}
