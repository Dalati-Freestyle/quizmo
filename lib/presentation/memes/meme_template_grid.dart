/// The templates of a meme set as tiles with a search: a set of this device
/// (`meme_library_ui.dart`) or one on the server (`server_library/`).
library;

import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../common/adaptive_layout.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import 'meme_library_ui.dart';

/// Tiles of one width below the [header].
///
/// Only the rows on screen are built (a set may hold thousands of templates;
/// building all of them ran a phone out of memory).
class MemeTemplateGrid extends StatelessWidget {
  /// Creates the grid.
  const MemeTemplateGrid({
    required this.header,
    required this.itemCount,
    required this.itemBuilder,
    super.key,
  });

  /// Widgets above the tiles; they scroll along.
  final List<Widget> header;

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const gap = QuizmoSpace.md;
      final inner = constraints.maxWidth - 2 * QuizmoSpace.lg;
      // Tiles of one width that fill the line: two on a phone.
      final columns = ((inner + gap) / (200 + gap)).floor().clamp(2, 12);
      final width = ((inner - gap * (columns - 1)) / columns).floorToDouble();
      final rows = (itemCount / columns).ceil();
      return CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              QuizmoSpace.lg,
              QuizmoSpace.lg,
              QuizmoSpace.lg,
              0,
            ),
            sliver: SliverList.list(children: header),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              QuizmoSpace.lg,
              0,
              QuizmoSpace.lg,
              QuizmoSpace.xxl,
            ),
            sliver: SliverList.builder(
              itemCount: rows,
              itemBuilder: (context, row) => Padding(
                padding: EdgeInsets.only(bottom: row < rows - 1 ? gap : 0),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var column = 0; column < columns; column++) ...[
                      if (column > 0) const SizedBox(width: gap),
                      SizedBox(
                        width: width,
                        child: row * columns + column < itemCount
                            ? itemBuilder(context, row * columns + column)
                            : null,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}

/// Search and filter of a set, and how many templates they leave.
class MemeTemplateFilter extends StatelessWidget {
  /// Creates the controls for [shown] of [total] templates.
  const MemeTemplateFilter({
    required this.search,
    required this.query,
    required this.onlyUntagged,
    required this.shown,
    required this.total,
    required this.onQuery,
    required this.onOnlyUntagged,
    super.key,
  });

  final TextEditingController search;
  final String query;
  final bool onlyUntagged;
  final int shown;
  final int total;
  final ValueChanged<String> onQuery;
  final ValueChanged<bool> onOnlyUntagged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const ValueKey('meme-set-search'),
          controller: search,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            hintText: context.tr('Vorlagen durchsuchen'),
            suffixIcon: query.isEmpty
                ? null
                : IconButton(
                    tooltip: context.tr('Suche löschen'),
                    icon: const Icon(Icons.close),
                    onPressed: () {
                      search.clear();
                      onQuery('');
                    },
                  ),
          ),
          onChanged: onQuery,
        ),
        const SizedBox(height: QuizmoSpace.md),
        Row(
          children: [
            FilterChip(
              key: const ValueKey('meme-filter-untagged'),
              label: Text(context.tr('Ohne Textfelder')),
              selected: onlyUntagged,
              onSelected: onOnlyUntagged,
            ),
            const SizedBox(width: QuizmoSpace.md),
            Expanded(
              child: Text(
                shown == total
                    ? context.tr('{0} Vorlagen', [shown])
                    : context.tr('{0} von {1} Vorlagen', [shown, total]),
                textAlign: TextAlign.end,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: QuizmoSpace.lg),
        if (shown == 0)
          query.trim().isNotEmpty
              ? EmptyHint(
                  context.tr('Keine Vorlage passt zu „{0}“.', [query.trim()]),
                  icon: Icons.search_off,
                )
              : EmptyHint(
                  context.tr('Alle Vorlagen haben Textfelder.'),
                  icon: Icons.label_outline,
                ),
      ],
    );
  }
}

/// One template in a [MemeTemplateGrid].
class MemeTemplateTile extends StatelessWidget {
  /// Creates the tile of [image].
  const MemeTemplateTile({
    required this.image,
    super.key,
    required this.selected,
    required this.onEdit,
    required this.onSelect,
    this.preview,
    this.action,
  });

  final MemeImage image;
  final bool selected;
  final VoidCallback onEdit;
  final ValueChanged<bool> onSelect;

  /// Shown instead of the picture of [image], e.g. one that is loaded first.
  final Widget? preview;

  /// Shown instead of the button that edits the text boxes.
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final status = image.isTagged
        ? context.tr('{0} Textfelder', [image.boxes.length])
        : context.tr('Ohne Textfelder');
    return Card(
      key: ValueKey('meme-template-${image.id}'),
      clipBehavior: Clip.antiAlias,
      shape: selected
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(QuizmoRadius.md),
              side: BorderSide(color: scheme.primary, width: 2),
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Stack(
            children: [
              // Every tile the same height, whatever the picture's shape.
              AspectRatio(
                aspectRatio: 4 / 3,
                child: ColoredBox(
                  color: scheme.surfaceContainerHighest,
                  child: InkWell(
                    onTap: onEdit,
                    child: Center(
                      child: preview ?? MemeBoxPreview(image: image),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: QuizmoSpace.sm,
                top: QuizmoSpace.sm,
                // On its own ground, so the box shows on any picture.
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: scheme.surface.withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(QuizmoRadius.sm),
                  ),
                  child: SizedBox.square(
                    dimension: 40,
                    child: Checkbox(
                      value: selected,
                      onChanged: (value) => onSelect(value ?? false),
                      semanticLabel: context.tr('{0} auswählen', [image.name]),
                    ),
                  ),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              QuizmoSpace.sm,
              QuizmoSpace.sm,
              QuizmoSpace.xs,
              QuizmoSpace.sm,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        image.name.isEmpty ? context.tr('Vorlage') : image.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: 2),
                      Tooltip(
                        message: image.isTagged
                            ? status
                            : context.tr('Ohne Textfelder (oben/unten)'),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              image.isTagged
                                  ? Icons.label_outline
                                  : Icons.label_off_outlined,
                              size: 16,
                              color: image.isTagged
                                  ? scheme.outline
                                  : QuizmoColors.of(context).warning,
                            ),
                            const SizedBox(width: QuizmoSpace.xs),
                            Flexible(
                              child: Text(
                                status,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                action ??
                    IconButton(
                      tooltip: context.tr('Textfelder bearbeiten'),
                      // Leaves the words beside it their room in a narrow tile.
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.edit_outlined),
                      onPressed: onEdit,
                    ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
