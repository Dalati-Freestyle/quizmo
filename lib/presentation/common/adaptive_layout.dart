/// Responsive layout primitives shared by the host and the player shell.
///
/// The same widget tree has to work on a phone held in one hand and on a
/// browser window stretched across a 27" display, so every screen describes
/// itself as a list of panels and lets this file decide the column count.
library;

import 'package:material_ui/material_ui.dart';

import 'quizmo_theme.dart';

/// Width classes used across the app.
enum FormFactor {
  /// Phones and narrow browser windows.
  compact,

  /// Tablets, split-screen desktop windows.
  medium,

  /// Full desktop and TV sized windows.
  expanded;

  /// Whether this class should render a multi column layout.
  bool get isWide => this != FormFactor.compact;
}

/// Breakpoints in logical pixels.
abstract final class Breakpoints {
  /// Upper bound of [FormFactor.compact].
  static const double compact = 720;

  /// Upper bound of [FormFactor.medium].
  static const double medium = 1180;
}

/// Returns the [FormFactor] for [width].
FormFactor formFactorForWidth(double width) {
  if (width < Breakpoints.compact) return FormFactor.compact;
  if (width < Breakpoints.medium) return FormFactor.medium;
  return FormFactor.expanded;
}

/// Returns the [FormFactor] of the nearest [MediaQuery].
FormFactor formFactorOf(BuildContext context) =>
    formFactorForWidth(MediaQuery.sizeOf(context).width);

/// Arranges [panels] into one, two or three scrolling columns.
///
/// Panels are distributed round robin, which keeps the visual weight balanced
/// without needing an intrinsic height pass.
class AdaptivePanelGrid extends StatelessWidget {
  /// Creates a panel grid.
  const AdaptivePanelGrid({
    required this.panels,
    this.padding = const EdgeInsets.all(QuizmoSpace.lg),
    this.spacing = QuizmoSpace.lg,
    this.widePanelIndex,
    super.key,
  });

  /// The panels to lay out, in priority order.
  final List<Widget> panels;

  /// Index of a panel in [panels] that needs room (for example a wide board).
  ///
  /// In the three column layout it gets the middle column on its own, twice as
  /// wide as the outer columns, which share the remaining panels. One and two
  /// column layouts are unaffected.
  final int? widePanelIndex;

  /// Outer padding of the grid.
  final EdgeInsets padding;

  /// Gap between panels and columns.
  final double spacing;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columnCount = switch (formFactorForWidth(constraints.maxWidth)) {
          FormFactor.compact => 1,
          FormFactor.medium => 2,
          FormFactor.expanded => 3,
        };

        if (columnCount == 1) {
          return ListView.separated(
            padding: padding,
            itemCount: panels.length,
            separatorBuilder: (_, _) => SizedBox(height: spacing),
            itemBuilder: (_, index) => panels[index],
          );
        }

        final columns = List.generate(columnCount, (_) => <Widget>[]);
        final flexes = List.filled(columnCount, 1);
        final wide = widePanelIndex;
        if (columnCount == 3 &&
            wide != null &&
            wide >= 0 &&
            wide < panels.length) {
          columns[1].add(panels[wide]);
          flexes[1] = 2;
          var outer = 0;
          for (var index = 0; index < panels.length; index++) {
            if (index == wide) continue;
            columns[outer.isEven ? 0 : 2].add(panels[index]);
            outer++;
          }
        } else {
          for (var index = 0; index < panels.length; index++) {
            columns[index % columnCount].add(panels[index]);
          }
        }

        return SingleChildScrollView(
          padding: padding,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var index = 0; index < columns.length; index++) ...[
                if (index > 0) SizedBox(width: spacing),
                Expanded(
                  flex: flexes[index],
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final panel in columns[index]) ...[
                        panel,
                        SizedBox(height: spacing),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// Marks content that sits inside a titled dashboard section frame.
///
/// Panels inside it drop their own title, which the frame already shows.
class InSectionFrame extends InheritedWidget {
  /// Marks [child] as framed.
  const InSectionFrame({required super.child, super.key});

  /// Whether [context] is inside a section frame.
  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<InSectionFrame>() != null;

  @override
  bool updateShouldNotify(InSectionFrame oldWidget) => false;
}

/// A titled surface used for every dashboard section.
class PanelCard extends StatelessWidget {
  /// Creates a titled panel.
  const PanelCard({
    required this.title,
    required this.child,
    this.icon,
    this.trailing,
    super.key,
  });

  /// Headline of the panel.
  final String title;

  /// Panel body.
  final Widget child;

  /// Optional leading icon.
  final IconData? icon;

  /// Optional trailing action.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final framed = InSectionFrame.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(QuizmoSpace.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (framed) ...[
              if (trailing != null) ...[
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: trailing,
                ),
                const SizedBox(height: QuizmoSpace.sm),
              ],
            ] else ...[
              Row(
                children: [
                  if (icon != null) ...[
                    Icon(icon, size: 20, color: scheme.onSurfaceVariant),
                    const SizedBox(width: QuizmoSpace.sm),
                  ],
                  Expanded(
                    child: Text(
                      title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (trailing != null) ?trailing,
                ],
              ),
              const SizedBox(height: QuizmoSpace.md),
            ],
            child,
          ],
        ),
      ),
    );
  }
}

/// A compact label/value row used inside panels.
class InfoRow extends StatelessWidget {
  /// Creates an info row.
  const InfoRow({
    required this.label,
    required this.value,
    this.icon,
    super.key,
  });

  /// Left hand label.
  final String label;

  /// Right hand value.
  final String value;

  /// Optional leading icon.
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: QuizmoSpace.xs),
      child: Row(
        children: [
          if (icon != null) ...[
            Icon(icon, size: 16, color: scheme.onSurfaceVariant),
            const SizedBox(width: QuizmoSpace.sm),
          ],
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const Spacer(),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: scheme.onSurface,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Placeholder shown when a panel has nothing to display.
class EmptyHint extends StatelessWidget {
  /// Creates an empty state hint.
  const EmptyHint(this.message, {this.icon, super.key});

  /// Explanatory text.
  final String message;

  /// Optional illustration icon.
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // onSurfaceVariant instead of outline: the hint is text and must reach
    // 4.5:1 on the card.
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: QuizmoSpace.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              icon ?? Icons.info_outline,
              size: 18,
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: QuizmoSpace.sm),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
