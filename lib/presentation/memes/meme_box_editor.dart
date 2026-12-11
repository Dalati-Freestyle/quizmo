/// Editor of the text boxes of one meme template (#116): draw boxes on the
/// picture, move and resize them, or type their position (keyboard and
/// screen reader path); suggests boxes for white areas.
library;

import 'package:flutter/material.dart';

import '../../core/engine/meme_text_areas.dart';
import '../../core/models/models.dart';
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
    final suggested = suggestMemeTextBoxes(widget.image.asset.bytes!);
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
    final scheme = Theme.of(context).colorScheme;
    final picture = MemeView(
      imageId: widget.image.id,
      template: widget.image,
      boxes: boxes,
      texts: [for (final box in boxes) box.defaultText.isEmpty ? _sample : ''],
      overlay: (context, size) => Stack(
        children: [
          // Drawing a new box on free space.
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => setState(() => selected = null),
              onPanStart: (details) {
                _drawStart = details.localPosition;
              },
              onPanUpdate: (details) {
                final start = _drawStart;
                if (start == null) return;
                final end = details.localPosition;
                setState(() {
                  _drawing = MemeTextBox(
                    left: (start.dx < end.dx ? start.dx : end.dx) / size.width,
                    top: (start.dy < end.dy ? start.dy : end.dy) / size.height,
                    right: (start.dx > end.dx ? start.dx : end.dx) / size.width,
                    bottom:
                        (start.dy > end.dy ? start.dy : end.dy) / size.height,
                  );
                });
              },
              onPanEnd: (_) {
                final drawn = _drawing;
                _drawStart = null;
                setState(() => _drawing = null);
                if (drawn == null) return;
                final clamped = drawn.copyWith(
                  left: drawn.left.clamp(0, 1),
                  top: drawn.top.clamp(0, 1),
                  right: drawn.right.clamp(0, 1),
                  bottom: drawn.bottom.clamp(0, 1),
                );
                if (clamped.validationErrors.isEmpty) _add(clamped);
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
              color: scheme.primary,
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
                    border: Border.all(color: scheme.primary, width: 2),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.image.name.isEmpty
              ? context.tr('Textfelder')
              : context.tr('Textfelder: {0}', [widget.image.name]),
        ),
        actions: [
          TextButton.icon(
            key: const ValueKey('meme-box-suggest'),
            onPressed: _suggest,
            icon: const Icon(Icons.auto_fix_high),
            label: Text(context.tr('Textfelder erkennen')),
          ),
          TextButton.icon(
            key: const ValueKey('meme-box-save'),
            onPressed: () {
              final edited = widget.image.copyWith(boxes: boxes);
              if (edited.validationErrors.isNotEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      edited.validationErrors.map(context.tr).join(' '),
                    ),
                  ),
                );
                return;
              }
              Navigator.of(context).pop(edited);
            },
            icon: const Icon(Icons.check),
            label: Text(context.tr('Speichern')),
          ),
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
          );
          if (wide) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 3,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        help,
                        const SizedBox(height: 12),
                        Flexible(child: picture),
                      ],
                    ),
                  ),
                ),
                SizedBox(width: 380, child: list),
              ],
            );
          }
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [help, const SizedBox(height: 12), picture, list],
          );
        },
      ),
    );
  }
}

class _BoxHandle extends StatelessWidget {
  const _BoxHandle({
    required this.box,
    required this.size,
    required this.index,
    required this.selected,
    required this.color,
    required this.onSelect,
    required this.onChanged,
    super.key,
  });

  final MemeTextBox box;
  final Size size;
  final int index;
  final bool selected;
  final Color color;
  final VoidCallback onSelect;
  final ValueChanged<MemeTextBox> onChanged;

  @override
  Widget build(BuildContext context) {
    final rect = Rect.fromLTRB(
      box.left * size.width,
      box.top * size.height,
      box.right * size.width,
      box.bottom * size.height,
    );
    return Positioned.fromRect(
      rect: rect,
      child: Semantics(
        label: context.tr('Textfeld {0}', [index + 1]),
        selected: selected,
        button: true,
        onTap: onSelect,
        child: GestureDetector(
          onTap: onSelect,
          onPanStart: (_) => onSelect(),
          onPanUpdate: (details) => onChanged(
            box.movedBy(
              details.delta.dx / size.width,
              details.delta.dy / size.height,
            ),
          ),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(color: color, width: selected ? 3 : 1.5),
                    color: color.withValues(alpha: selected ? 0.12 : 0.04),
                  ),
                ),
              ),
              Positioned(
                left: 2,
                top: 2,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  color: color,
                  child: Text(
                    '${index + 1}',
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                ),
              ),
              if (selected)
                Positioned(
                  right: -10,
                  bottom: -10,
                  child: GestureDetector(
                    onPanUpdate: (details) {
                      final right = (box.right + details.delta.dx / size.width)
                          .clamp(box.left + 0.02, 1.0);
                      final bottom =
                          (box.bottom + details.delta.dy / size.height).clamp(
                            box.top + 0.02,
                            1.0,
                          );
                      onChanged(box.copyWith(right: right, bottom: bottom));
                    },
                    child: CircleAvatar(
                      radius: 10,
                      backgroundColor: color,
                      child: const Icon(
                        Icons.open_in_full,
                        size: 12,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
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
  Widget build(BuildContext context) => ListView(
    shrinkWrap: true,
    physics: const ClampingScrollPhysics(),
    padding: const EdgeInsets.all(12),
    children: [
      for (final (index, box) in boxes.indexed)
        Card(
          child: ExpansionTile(
            key: ValueKey('meme-box-tile-$index-${index == selected}'),
            initiallyExpanded: index == selected,
            onExpansionChanged: (open) {
              if (open) onSelect(index);
            },
            title: Text(context.tr('Textfeld {0}', [index + 1])),
            subtitle: box.hint.isEmpty ? null : Text(box.hint),
            trailing: IconButton(
              tooltip: context.tr('Textfeld löschen'),
              icon: const Icon(Icons.delete_outline),
              onPressed: () => onRemove(index),
            ),
            childrenPadding: const EdgeInsets.all(12),
            children: [
              _BoxFields(box: box, onChanged: (next) => onChanged(index, next)),
            ],
          ),
        ),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        key: const ValueKey('meme-box-add'),
        onPressed: onAdd,
        icon: const Icon(Icons.add),
        label: Text(context.tr('Textfeld hinzufügen')),
      ),
    ],
  );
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
    ) => SizedBox(
      width: 80,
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            percent(
              context.tr('Links'),
              box.left,
              (v) => box.copyWith(left: v),
            ),
            percent(context.tr('Oben'), box.top, (v) => box.copyWith(top: v)),
            percent(
              context.tr('Rechts'),
              box.right,
              (v) => box.copyWith(right: v),
            ),
            percent(
              context.tr('Unten'),
              box.bottom,
              (v) => box.copyWith(bottom: v),
            ),
          ],
        ),
        const SizedBox(height: 8),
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
        const SizedBox(height: 8),
        SegmentedButton<MemeTextStyle>(
          segments: [
            ButtonSegment(
              value: MemeTextStyle.outline,
              label: Text(context.tr('Weiß mit Rand')),
            ),
            ButtonSegment(
              value: MemeTextStyle.plainDark,
              label: Text(context.tr('Schwarz')),
            ),
            ButtonSegment(
              value: MemeTextStyle.plainLight,
              label: Text(context.tr('Weiß')),
            ),
          ],
          selected: {box.style},
          onSelectionChanged: (value) =>
              onChanged(box.copyWith(style: value.single)),
        ),
        const SizedBox(height: 8),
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
        const SizedBox(height: 8),
        Text(context.tr('Drehung: {0}°', [box.rotation.round()])),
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
