/// Controls for the text boxes of a meme that the caption editor of the party
/// (#116, #140), the template editor and the meme creator (#206) share.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../common/claim_drag.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import 'meme_view.dart';

/// Text boxes on the template while captioning: a box moves with the
/// finger, the selected one has a handle at its lower right corner that
/// changes width and height (#140).
class MemeBoxesOverlay extends StatefulWidget {
  /// Draws [boxes] on a picture of [size].
  const MemeBoxesOverlay({
    required this.size,
    required this.boxes,
    required this.selected,
    required this.onSelect,
    required this.onChanged,
    super.key,
  });

  final Size size;
  final List<MemeTextBox> boxes;
  final int? selected;
  final ValueChanged<int> onSelect;
  final void Function(int index, MemeTextBox box) onChanged;

  @override
  State<MemeBoxesOverlay> createState() => _MemeBoxesOverlayState();
}

class _MemeBoxesOverlayState extends State<MemeBoxesOverlay> {
  Offset? _start;
  MemeTextBox? _original;

  static const double _handle = 22;

  void _begin(int index, PointerDownEvent event) {
    widget.onSelect(index);
    _start = event.position;
    _original = widget.boxes[index];
  }

  void _end(PointerEvent _) => _start = _original = null;

  void _drag(
    int index,
    PointerMoveEvent event,
    MemeTextBox Function(MemeTextBox, double, double) apply,
  ) {
    final start = _start;
    final original = _original;
    if (start == null || original == null) return;
    widget.onChanged(
      index,
      apply(
        original,
        (event.position.dx - start.dx) / widget.size.width,
        (event.position.dy - start.dy) / widget.size.height,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = QuizmoColors.of(context);
    final size = widget.size;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        for (final (index, box) in widget.boxes.indexed) ...[
          Positioned.fromRect(
            rect: Rect.fromLTRB(
              box.left * size.width,
              box.top * size.height,
              box.right * size.width,
              box.bottom * size.height,
            ),
            // Dragging a box never scrolls the page (touch screens).
            child: ClaimDrag(
              child: Listener(
                key: ValueKey('meme-extra-box-$index'),
                behavior: HitTestBehavior.opaque,
                onPointerDown: (event) => _begin(index, event),
                onPointerMove: (event) =>
                    _drag(index, event, (box, dx, dy) => box.movedBy(dx, dy)),
                onPointerUp: _end,
                onPointerCancel: _end,
                // The accent on a dark hairline: an edge that shows on any
                // picture; the selected box has the thick one.
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(color: colors.onMarquee),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(1),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: colors.marquee,
                          width: index == widget.selected ? 3 : 1.5,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (index == widget.selected)
            Positioned(
              // Whole even at the edge of the picture, which clips.
              left: math.min(
                box.right * size.width - _handle / 2,
                size.width - _handle,
              ),
              top: math.min(
                box.bottom * size.height - _handle / 2,
                size.height - _handle,
              ),
              width: _handle,
              height: _handle,
              child: MouseRegion(
                cursor: SystemMouseCursors.resizeDownRight,
                child: ClaimDrag(
                  child: Listener(
                    key: ValueKey('meme-extra-resize-$index'),
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: (event) => _begin(index, event),
                    onPointerMove: (event) => _drag(
                      index,
                      event,
                      (box, dx, dy) => box.resizedBy(dx, dy),
                    ),
                    onPointerUp: _end,
                    onPointerCancel: _end,
                    // The buttons below the picture do the same for keyboards
                    // and screen readers.
                    child: ExcludeSemantics(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.marquee,
                          shape: BoxShape.circle,
                          border: Border.all(color: colors.onMarquee, width: 2),
                        ),
                        child: Icon(
                          Icons.open_in_full,
                          size: 12,
                          color: colors.onMarquee,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ],
    );
  }
}

/// The buttons that move and size [box] without a pointer.
List<Widget> memeBoxMoveButtons(
  BuildContext context, {
  required int index,
  required MemeTextBox box,
  required ValueChanged<MemeTextBox> onChanged,
}) {
  MemeTextBox resized(double factor) {
    final width = (box.width * factor).clamp(0.08, 1.0);
    final height = (box.height * factor).clamp(0.05, 1.0);
    final left = box.left.clamp(0.0, 1 - width);
    final top = box.top.clamp(0.0, 1 - height);
    return box.copyWith(
      left: left,
      top: top,
      right: left + width,
      bottom: top + height,
    );
  }

  return [
    for (final (icon, dx, dy, label) in [
      (Icons.arrow_back, -0.03, 0.0, 'Nach links'),
      (Icons.arrow_upward, 0.0, -0.03, 'Nach oben'),
      (Icons.arrow_downward, 0.0, 0.03, 'Nach unten'),
      (Icons.arrow_forward, 0.03, 0.0, 'Nach rechts'),
    ])
      IconButton(
        tooltip: context.tr(label),
        icon: Icon(icon),
        onPressed: () => onChanged(box.movedBy(dx, dy)),
      ),
    IconButton(
      tooltip: context.tr('Kleiner'),
      icon: const Icon(Icons.zoom_out),
      onPressed: () => onChanged(resized(0.85)),
    ),
    IconButton(
      tooltip: context.tr('Größer'),
      icon: const Icon(Icons.zoom_in),
      onPressed: () => onChanged(resized(1.15)),
    ),
    // Width and height on their own: any format (#140).
    for (final (key, icon, dx, dy, label) in [
      ('narrower', Icons.compress, -0.04, 0.0, 'Schmaler'),
      ('wider', Icons.expand, 0.04, 0.0, 'Breiter'),
      ('lower', Icons.vertical_align_center, 0.0, -0.03, 'Niedriger'),
      ('higher', Icons.height, 0.0, 0.03, 'Höher'),
    ])
      IconButton(
        key: ValueKey('meme-extra-$key-$index'),
        tooltip: context.tr(label),
        icon: RotatedBox(quarterTurns: dx != 0 ? 1 : 0, child: Icon(icon)),
        onPressed: () => onChanged(box.resizedBy(dx, dy)),
      ),
  ];
}

/// The colour of the text in [box] (#218). On a white box the text is always
/// black, so the other colours are off there.
class MemeStyleChips extends StatelessWidget {
  /// Offers the colours for [box].
  const MemeStyleChips({required this.box, required this.onChanged, super.key});

  final MemeTextBox box;
  final ValueChanged<MemeTextBox> onChanged;

  // Chips as for the font: three segments in one line cut the longest label
  // off in the side column and on a phone.
  @override
  Widget build(BuildContext context) => Wrap(
    spacing: QuizmoSpace.sm,
    runSpacing: QuizmoSpace.xs,
    children: [
      for (final (value, text) in const [
        (MemeTextStyle.outline, 'Weiß mit Rand'),
        (MemeTextStyle.plainDark, 'Schwarz'),
        (MemeTextStyle.plainLight, 'Weiß'),
      ])
        ChoiceChip(
          key: ValueKey('meme-style-${value.name}'),
          label: Text(context.tr(text)),
          selected: box.whiteBackground
              ? value == MemeTextStyle.plainDark
              : box.style == value,
          onSelected: box.whiteBackground && value != MemeTextStyle.plainDark
              ? null
              : (_) => onChanged(box.copyWith(style: value)),
        ),
    ],
  );
}

/// How the text of a box looks: style, font, white box, alignment, rotation.
class MemeBoxAppearance extends StatelessWidget {
  /// Edits the look of [box].
  const MemeBoxAppearance({
    required this.box,
    required this.onChanged,
    super.key,
  });

  final MemeTextBox box;
  final ValueChanged<MemeTextBox> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = theme.textTheme.labelLarge;
    final note = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MemeStyleChips(box: box, onChanged: onChanged),
        const SizedBox(height: QuizmoSpace.lg),
        Text(context.tr('Schrift'), style: label),
        const SizedBox(height: QuizmoSpace.xs),
        MemeFontChips(
          selected: box.font,
          onSelected: (font) => onChanged(box.copyWith(font: font)),
        ),
        const SizedBox(height: QuizmoSpace.xs),
        Text(
          context.tr(
            'Impact, Arial und Serif sind Systemschriften: Geräte ohne sie (z. B. Browser) zeigen Roboto.',
          ),
          style: note,
        ),
        const SizedBox(height: QuizmoSpace.sm),
        // Text on a white box, e.g. over a busy part of the picture.
        SwitchListTile(
          key: const ValueKey('meme-box-white'),
          contentPadding: EdgeInsets.zero,
          value: box.whiteBackground,
          onChanged: (value) => onChanged(
            box.copyWith(
              whiteBackground: value,
              style: value ? MemeTextStyle.plainDark : box.style,
            ),
          ),
          title: Text(context.tr('Weißer Kasten hinter dem Text')),
        ),
        const SizedBox(height: QuizmoSpace.sm),
        SegmentedButton<MemeTextAlign>(
          segments: [
            ButtonSegment(
              value: MemeTextAlign.left,
              icon: const Icon(Icons.format_align_left),
              tooltip: context.tr('Links'),
            ),
            ButtonSegment(
              value: MemeTextAlign.center,
              icon: const Icon(Icons.format_align_center),
              tooltip: context.tr('Mitte'),
            ),
            ButtonSegment(
              value: MemeTextAlign.right,
              icon: const Icon(Icons.format_align_right),
              tooltip: context.tr('Rechts'),
            ),
          ],
          selected: {box.align},
          onSelectionChanged: (value) =>
              onChanged(box.copyWith(align: value.single)),
        ),
        const SizedBox(height: QuizmoSpace.lg),
        Text(context.tr('Drehung: {0}°', [box.rotation.round()]), style: label),
        Slider(
          value: box.rotation.clamp(-45, 45),
          min: -45,
          max: 45,
          divisions: 90,
          label: '${box.rotation.round()}°',
          onChanged: (value) => onChanged(box.copyWith(rotation: value)),
        ),
      ],
    );
  }
}
