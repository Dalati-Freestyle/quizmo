/// Category input of the editor: pick a category of the quiz or of the
/// question pool, or type a new one.
library;

import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../pool/pool_categories.dart';

/// A text field for a category with a menu of the [categories] that already
/// exist in the quiz and, below them, those of the question pool
/// ([PoolCategories]). Choosing one fills the field, typing creates a new
/// one; questions and slides with the same category belong together.
class CategoryField extends StatelessWidget {
  /// Creates the field around [controller].
  const CategoryField({
    required this.controller,
    required this.categories,
    required this.label,
    this.helperText,
    this.onChanged,
    super.key,
  });

  final TextEditingController controller;

  /// Existing categories of the quiz, each once.
  final List<String> categories;
  final String label;
  final String? helperText;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List<String>>(
    valueListenable: PoolCategories.known,
    builder: (context, pool, _) {
      final own = {for (final category in categories) category.toLowerCase()};
      final fromPool = [
        for (final category in pool)
          if (!own.contains(category.toLowerCase())) category,
      ];
      return TextFormField(
        controller: controller,
        onChanged: onChanged,
        decoration: InputDecoration(
          labelText: label,
          helperText: helperText,
          helperMaxLines: 4,
          suffixIcon: categories.isEmpty && fromPool.isEmpty
              ? null
              : PopupMenuButton<String>(
                  key: const ValueKey('category-menu'),
                  tooltip: context.tr('Bestehende Kategorie wählen'),
                  icon: const Icon(Icons.arrow_drop_down),
                  onSelected: (category) {
                    controller.text = category;
                    onChanged?.call(category);
                  },
                  itemBuilder: (context) => [
                    for (final category in categories)
                      PopupMenuItem(value: category, child: Text(category)),
                    if (fromPool.isNotEmpty) ...[
                      if (categories.isNotEmpty) const PopupMenuDivider(),
                      PopupMenuItem(
                        enabled: false,
                        height: 32,
                        child: Text(
                          context.tr('Aus dem Fragenpool'),
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                      ),
                      for (final category in fromPool)
                        PopupMenuItem(
                          value: category,
                          child: Row(
                            children: [
                              const Icon(Icons.inventory_2_outlined, size: 16),
                              const SizedBox(width: 8),
                              Flexible(child: Text(category)),
                            ],
                          ),
                        ),
                    ],
                  ],
                ),
        ),
      );
    },
  );
}
