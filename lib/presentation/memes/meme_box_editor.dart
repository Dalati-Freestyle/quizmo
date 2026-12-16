/// Editor of the text boxes of one meme template (#116): draw boxes on the
/// picture, move and resize them, or type their position (keyboard and
/// screen reader path); suggests boxes for white areas.
library;

import 'package:flutter/material.dart';

import '../../core/engine/meme_text_areas.dart';
import '../../core/models/models.dart';
import '../common/adaptive_layout.dart';
import '../common/claim_drag.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import 'meme_view.dart';

/// Edits the boxes of [image]; pops with the edited template, or `null`.
class MemeBoxEditorPage extends StatefulWidget {
  /// Opens the editor for [image].
  const MemeBoxEditorPage({required this.image, super.key});

  /// The template (with bytes).
  final MemeImage image;

  @override
  State<MemeBoxEditorPage> createState() => _MemeBoxEditorPageState();
}

class _MemeBoxEditorPageState extends State<MemeBoxEditorPage> {
  late List<MemeTextBox> boxes = [...widget.image.boxes];
  int? selected;
  Offset? _drawStart;
  MemeTextBox? _drawing;

  static const _sample = 'Beispieltext';

  void _set(int index, MemeTextBox box) => setState(() => boxes[index] = box);

  void _add([MemeTextBox? box]) {
    if (boxes.length >= 8) return;
    setState(() {
      boxes.add(
        box ??
            const MemeTextBox(left: 0.25, top: 0.4, right: 0.75, bottom: 0.6),
      );
      selected = boxes.length - 1;
    });
  }

  void _suggest() {
    final still = widget.image.stillBytes;
    final suggested = still == null
        ? const <MemeTextBox>[]
        : suggestMemeTextBoxes(still);
    if (suggested.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('Keine weißen Flächen gefunden.'))),
      );
      return;
    }
    setState(() {
      boxes = [...boxes, ...suggested].take(8).toList();
      selected = boxes.length - 1;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          context.tr('{0} Textfelder vorgeschlagen. Prüfen und speichern.', [
            suggested.length,
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // The marks on the picture are in the lit colour (the accent of the
    // Meme-Party look) in both themes (with dark content
    // on it): the ink of the light theme would vanish on a dark picture.
    final colors = QuizmoColors.of(context);
    final picture = MemeView(
      imageId: widget.image.id,
      template: widget.image,
      boxes: boxes,
      texts: [for (final box in boxes) box.defaultText.isEmpty ? _sample : ''],
      // Drawing, moving and resizing never scroll the page (touch screens).
      overlay: (context, size) => ClaimDrag(
        child: Stack(
          children: [
            // Drawing a new box on free space. Raw pointer events: no gesture
            // arena, so the box follows the pointer from the first pixel.
            Positioned.fill(
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (event) {
                  _drawStart = event.localPosition;
                  setState(() => selected = null);
                },
                onPointerMove: (event) {
                  final start = _drawStart;
                  if (start == null) return;
                  final end = Offset(
                    event.localPosition.dx.clamp(0, size.width),
                    event.localPosition.dy.clamp(0, size.height),
                  );
                  setState(() {
                    _drawing = MemeTextBox(
                      left:
                          (start.dx < end.dx ? start.dx : end.dx) / size.width,
                      top:
                          (start.dy < end.dy ? start.dy : end.dy) / size.height,
                      right:
                          (start.dx > end.dx ? start.dx : end.dx) / size.width,
                      bottom:
                          (start.dy > end.dy ? start.dy : end.dy) / size.height,
                    );
                  });
                },
                onPointerUp: (_) {
                  final drawn = _drawing;
                  _drawStart = null;
                  setState(() => _drawing = null);
                  if (drawn != null && drawn.validationErrors.isEmpty) {
                    _add(drawn);
                  }
                },
                onPointerCancel: (_) {
                  _drawStart = null;
                  setState(() => _drawing = null);
                },
              ),
            ),
            for (final (index, box) in boxes.indexed)
              _BoxHandle(
                key: ValueKey('meme-box-$index'),
                box: box,
                size: size,
                index: index,
                selected: index == selected,
                color: colors.marquee,
                onColor: colors.onMarquee,
                onSelect: () => setState(() => selected = index),
                onChanged: (next) => _set(index, next),
              ),
            if (_drawing case final box?)
              Positioned.fromRect(
                rect: Rect.fromLTRB(
                  box.left * size.width,
                  box.top * size.height,
                  box.right * size.width,
                  box.bottom * size.height,
                ),
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(color: colors.marquee, width: 2),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    void save() {
      final edited = widget.image.copyWith(boxes: boxes);
      if (edited.validationErrors.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(edited.validationErrors.map(context.tr).join(' ')),
          ),
        );
        return;
      }
      Navigator.of(context).pop(edited);
    }

    // On a phone the bar keeps room for the name: detecting becomes an icon.
    final compact = !formFactorOf(context).isWide;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.image.name.isEmpty
              ? context.tr('Textfelder')
              : context.tr('Textfelder: {0}', [widget.image.name]),
        ),
        actions: [
          if (compact)
            IconButton(
              key: const ValueKey('meme-box-suggest'),
              tooltip: context.tr('Textfelder erkennen'),
              onPressed: _suggest,
              icon: const Icon(Icons.auto_fix_high),
            )
          else
            TextButton.icon(
              key: const ValueKey('meme-box-suggest'),
              onPressed: _suggest,
              icon: const Icon(Icons.auto_fix_high),
              label: Text(context.tr('Textfelder erkennen')),
            ),
          const SizedBox(width: QuizmoSpace.xs),
          // Saving is the marked action of the page.
          FilledButton.tonalIcon(
            key: const ValueKey('meme-box-save'),
            style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
            onPressed: save,
            icon: const Icon(Icons.check),
            label: Text(context.tr('Speichern')),
          ),
          const SizedBox(width: QuizmoSpace.sm),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth > 900;
          final list = _BoxList(
            boxes: boxes,
            selected: selected,
            onSelect: (index) => setState(() => selected = index),
            onChanged: _set,
            onRemove: (index) => setState(() {
              boxes.removeAt(index);
              selected = null;
            }),
            onAdd: boxes.length < 8 ? () => _add() : null,
          );
          final help = Text(
            context.tr(
              'Ziehe auf dem Bild ein Rechteck auf, um ein Textfeld anzulegen. Ein Feld lässt sich verschieben und an der Ecke unten rechts vergrößern. Ohne eigene Felder gibt es Text oben und unten.',
            ),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.45,
            ),
          );
          if (wide) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 3,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      QuizmoSpace.lg,
                      QuizmoSpace.lg,
                      QuizmoSpace.sm,
                      QuizmoSpace.lg,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        help,
                        const SizedBox(height: QuizmoSpace.md),
                        Flexible(child: picture),
                      ],
                    ),
                  ),
                ),
                SizedBox(width: 400, child: list),
              ],
            );
          }
          return ListView(
            padding: const EdgeInsets.symmetric(vertical: QuizmoSpace.lg),
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: QuizmoSpace.lg),
                child: help,
              ),
              const SizedBox(height: QuizmoSpace.md),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: QuizmoSpace.lg),
                // The whole picture is a drawing area, so a tall one must leave
                // room to scroll the page by.
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: constraints.maxHeight * 0.7,
                  ),
                  child: picture,
                ),
              ),
              list,
            ],
          );
        },
      ),
    );
  }
}

class _BoxHandle extends StatefulWidget {
  const _BoxHandle({
    required this.box,
    required this.size,
    required this.index,
    required this.selected,
    required this.color,
    required this.onColor,
    required this.onSelect,
    required this.onChanged,
    super.key,
  });

  final MemeTextBox box;
  final Size size;
  final int index;
  final bool selected;

  /// Colour of the frame, the number and the corner.
  final Color color;

  /// Content on [color].
  final Color onColor;
  final VoidCallback onSelect;
  final ValueChanged<MemeTextBox> onChanged;

  @override
  State<_BoxHandle> createState() => _BoxHandleState();
}

/// Moves (or, at the corner, resizes) a box with raw pointer events: the
/// box follows the pointer at once (no drag slop, no gesture arena), and the
/// position is computed from where the drag started, so a box stopped at the
/// edge of the picture does not drift away from the pointer.
class _BoxHandleState extends State<_BoxHandle> {
  Offset? _start;
  MemeTextBox? _original;
  bool _resizing = false;

  static const _corner = 28.0;

  void _down(PointerDownEvent event, {required bool resize}) {
    // The corner's listener sees the pointer first; the box's own listener
    // (outer) must not turn the resize into a move.
    if (!resize && _resizing && _start == event.position) return;
    widget.onSelect();
    _start = event.position;
    _original = widget.box;
    _resizing = resize;
  }

  void _move(PointerMoveEvent event) {
    final start = _start;
    final original = _original;
    if (start == null || original == null) return;
    final dx = (event.position.dx - start.dx) / widget.size.width;
    final dy = (event.position.dy - start.dy) / widget.size.height;
    if (_resizing) {
      widget.onChanged(
        original.copyWith(
          right: (original.right + dx).clamp(original.left + 0.02, 1.0),
          bottom: (original.bottom + dy).clamp(original.top + 0.02, 1.0),
        ),
      );
    } else {
      widget.onChanged(original.movedBy(dx, dy));
    }
  }

  void _up(PointerEvent _) {
    _start = null;
    _original = null;
    _resizing = false;
  }

  @override
  Widget build(BuildContext context) {
    final box = widget.box;
    final size = widget.size;
    final color = widget.color;
    final rect = Rect.fromLTRB(
      box.left * size.width,
      box.top * size.height,
      box.right * size.width,
      box.bottom * size.height,
    );
    return Positioned.fromRect(
      rect: rect,
      child: Semantics(
        label: context.tr('Textfeld {0}', [widget.index + 1]),
        selected: widget.selected,
        button: true,
        onTap: widget.onSelect,
        child: MouseRegion(
          cursor: SystemMouseCursors.move,
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (event) => _down(event, resize: false),
            onPointerMove: _move,
            onPointerUp: _up,
            onPointerCancel: _up,
            child: Stack(
              children: [
                // A dark hairline around the accent frame: the frame shows on
                // bright and on dark parts of the picture.
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: widget.onColor.withValues(alpha: 0.6),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(1),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border.all(
                            color: color,
                            width: widget.selected ? 3 : 1.5,
                          ),
                          color: color.withValues(
                            alpha: widget.selected ? 0.12 : 0.04,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 1,
                  top: 1,
                  child: _BoxNumber(
                    index: widget.index,
                    color: color,
                    onColor: widget.onColor,
                    corner: true,
                  ),
                ),
                // Inside the box, so the whole corner can be grabbed.
                if (widget.selected)
                  Positioned(
                    right: 0,
                    bottom: 0,
                    width: _corner,
                    height: _corner,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.resizeDownRight,
                      child: Listener(
                        behavior: HitTestBehavior.opaque,
                        // Moves and ups reach the box's listener as well.
                        onPointerDown: (event) => _down(event, resize: true),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: color,
                            borderRadius: const BorderRadius.only(
                              topLeft: Radius.circular(QuizmoRadius.sm),
                            ),
                          ),
                          child: Icon(
                            Icons.open_in_full,
                            size: 16,
                            color: widget.onColor,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The number of a box: on the picture and, the same, in the list.
class _BoxNumber extends StatelessWidget {
  const _BoxNumber({
    required this.index,
    required this.color,
    required this.onColor,
    this.corner = false,
  });

  final int index;
  final Color color;
  final Color onColor;

  /// Sits in the corner of its box on the picture (small, square corners
  /// towards the frame).
  final bool corner;

  @override
  Widget build(BuildContext context) {
    final number = Container(
      constraints: BoxConstraints(
        minWidth: corner ? 16 : 28,
        minHeight: corner ? 16 : 28,
      ),
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: QuizmoSpace.xs),
      decoration: BoxDecoration(
        color: color,
        borderRadius: corner
            ? const BorderRadius.only(
                bottomRight: Radius.circular(QuizmoRadius.sm),
              )
            : BorderRadius.circular(QuizmoRadius.sm),
      ),
      child: Text(
        '${index + 1}',
        style: TextStyle(
          color: onColor,
          fontSize: corner ? 12 : 14,
          fontWeight: FontWeight.w700,
          height: 1.2,
        ),
      ),
    );
    // In the list the title next to it already says the number.
    return corner
        ? number
        : ExcludeSemantics(
            child: SizedBox.square(dimension: 28, child: number),
          );
  }
}

class _BoxList extends StatelessWidget {
  const _BoxList({
    required this.boxes,
    required this.selected,
    required this.onSelect,
    required this.onChanged,
    required this.onRemove,
    required this.onAdd,
  });

  final List<MemeTextBox> boxes;
  final int? selected;
  final ValueChanged<int> onSelect;
  final void Function(int index, MemeTextBox box) onChanged;
  final ValueChanged<int> onRemove;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = QuizmoColors.of(context);
    return ListView(
      shrinkWrap: true,
      physics: const ClampingScrollPhysics(),
      padding: const EdgeInsets.all(QuizmoSpace.lg),
      children: [
        for (final (index, box) in boxes.indexed) ...[
          Card(
            clipBehavior: Clip.antiAlias,
            // The box being edited is framed, as it is on the picture.
            shape: index == selected
                ? RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(QuizmoRadius.md),
                    side: BorderSide(color: scheme.primary, width: 2),
                  )
                : null,
            child: ExpansionTile(
              key: ValueKey('meme-box-tile-$index-${index == selected}'),
              initiallyExpanded: index == selected,
              onExpansionChanged: (open) {
                if (open) onSelect(index);
              },
              // The card is the frame; the tile draws no lines of its own.
              shape: const Border(),
              collapsedShape: const Border(),
              leading: _BoxNumber(
                index: index,
                color: colors.marquee,
                onColor: colors.onMarquee,
              ),
              title: Text(context.tr('Textfeld {0}', [index + 1])),
              subtitle: box.hint.isEmpty ? null : Text(box.hint),
              trailing: IconButton(
                tooltip: context.tr('Textfeld löschen'),
                icon: const Icon(Icons.delete_outline),
                onPressed: () => onRemove(index),
              ),
              childrenPadding: const EdgeInsets.fromLTRB(
                QuizmoSpace.lg,
                QuizmoSpace.xs,
                QuizmoSpace.lg,
                QuizmoSpace.lg,
              ),
              children: [
                _BoxFields(
                  box: box,
                  onChanged: (next) => onChanged(index, next),
                ),
              ],
            ),
          ),
          const SizedBox(height: QuizmoSpace.sm),
        ],
        OutlinedButton.icon(
          key: const ValueKey('meme-box-add'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(44),
          ),
          onPressed: onAdd,
          icon: const Icon(Icons.add),
          label: Text(context.tr('Textfeld hinzufügen')),
        ),
      ],
    );
  }
}

class _BoxFields extends StatelessWidget {
  const _BoxFields({required this.box, required this.onChanged});

  final MemeTextBox box;
  final ValueChanged<MemeTextBox> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget percent(
      String label,
      double value,
      MemeTextBox Function(double) set,
    ) => Expanded(
      child: TextFormField(
        key: ValueKey('$label-${(value * 100).round()}'),
        initialValue: '${(value * 100).round()}',
        keyboardType: TextInputType.number,
        decoration: InputDecoration(labelText: label, suffixText: '%'),
        onFieldSubmitted: (text) {
          final number = double.tryParse(text.replaceAll(',', '.'));
          if (number == null) return;
          final next = set((number / 100).clamp(0, 1));
          if (next.validationErrors.isEmpty) onChanged(next);
        },
      ),
    );
    final theme = Theme.of(context);
    final label = theme.textTheme.labelLarge;
    final note = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Four equal fields in one line.
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            percent(
              context.tr('Links'),
              box.left,
              (v) => box.copyWith(left: v),
            ),
            const SizedBox(width: QuizmoSpace.sm),
            percent(context.tr('Oben'), box.top, (v) => box.copyWith(top: v)),
            const SizedBox(width: QuizmoSpace.sm),
            percent(
              context.tr('Rechts'),
              box.right,
              (v) => box.copyWith(right: v),
            ),
            const SizedBox(width: QuizmoSpace.sm),
            percent(
              context.tr('Unten'),
              box.bottom,
              (v) => box.copyWith(bottom: v),
            ),
          ],
        ),
        const SizedBox(height: QuizmoSpace.xs),
        Row(
          children: [
            for (final (icon, dx, dy, label) in [
              (Icons.arrow_back, -0.02, 0.0, 'Nach links'),
              (Icons.arrow_upward, 0.0, -0.02, 'Nach oben'),
              (Icons.arrow_downward, 0.0, 0.02, 'Nach unten'),
              (Icons.arrow_forward, 0.02, 0.0, 'Nach rechts'),
            ])
              IconButton(
                tooltip: context.tr(label),
                icon: Icon(icon),
                onPressed: () => onChanged(box.movedBy(dx, dy)),
              ),
          ],
        ),
        const SizedBox(height: QuizmoSpace.sm),
        TextFormField(
          initialValue: box.hint,
          maxLength: 80,
          decoration: InputDecoration(
            labelText: context.tr('Hinweis für die Spielenden'),
          ),
          onChanged: (text) => onChanged(box.copyWith(hint: text)),
        ),
        TextFormField(
          initialValue: box.defaultText,
          maxLength: 200,
          decoration: InputDecoration(
            labelText: context.tr('Standardtext, wenn leer'),
          ),
          onChanged: (text) => onChanged(box.copyWith(defaultText: text)),
        ),
        const SizedBox(height: QuizmoSpace.sm),
        // Chips as for the font below: three segments in one line cut the
        // longest label off in the side column and on a phone.
        Wrap(
          spacing: QuizmoSpace.sm,
          runSpacing: QuizmoSpace.xs,
          children: [
            for (final (value, text) in const [
              (MemeTextStyle.outline, 'Weiß mit Rand'),
              (MemeTextStyle.plainDark, 'Schwarz'),
              (MemeTextStyle.plainLight, 'Weiß'),
            ])
              ChoiceChip(
                label: Text(context.tr(text)),
                selected: box.style == value,
                onSelected: (_) => onChanged(box.copyWith(style: value)),
              ),
          ],
        ),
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
